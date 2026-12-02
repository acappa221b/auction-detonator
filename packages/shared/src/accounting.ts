/**
 * The accounting engine: turns what the addon saw (ledger, money book, the money per day) into
 * transactions with a category, a confidence and a state (docs/COMPANION-FASE0.md, section 8).
 * Pure code: the same input always gives the same transactions, with the same ids.
 *
 * Rules against counting twice (section 8.3):
 * 1. An auction sale comes from its invoice. The gold that arrives by mail for it ("ahIn") is the
 *    payment of that sale (with its deposit back), never new income. Only auction gold that no
 *    invoice explains becomes a transaction (inferred), like rule 4.
 * 2. A purchase on the auction house comes from its invoice only ("Bought" news are not used).
 * 3. Gold between your own alts is a transfer (out on one, in on the other), never profit.
 * 4. The money per day ("finance") becomes a transaction only for the part no better source
 *    explains: per character and box, the precise transactions pay the box's gold first, oldest
 *    first, across days (a sale's gold may be taken from the mailbox days later); what is left of
 *    the box is inferred.
 * Unknown values stay null (never 0).
 */
import { asList, type LuaTable, type LuaValue } from "./savedvariables";

export type TxType = "income" | "expense" | "transfer_in" | "transfer_out" | "neutral";
export type Confidence = "confirmed" | "probable" | "inferred" | "unknown";
export type TxStatus = "confirmed" | "pending" | "unconfirmed" | "reclassified";
export type TimePrecision = "exact" | "mail_estimate" | "day";
export type CategoryKind = "income" | "expense" | "transfer" | "special";

export interface CategoryDef {
  id: string;
  parent: string | null;
  kind: CategoryKind;
  /** Key of the text in the app (pt-BR and en). */
  label: string;
  sort: number;
}

/** The built-in categories (the user can add rules and reclassify; these stay). */
export const CATEGORIES: CategoryDef[] = [
  { id: "inc.ah", parent: null, kind: "income", label: "cat.inc.ah", sort: 10 },
  { id: "inc.npc", parent: null, kind: "income", label: "cat.inc.npc", sort: 20 },
  { id: "inc.players", parent: null, kind: "income", label: "cat.inc.players", sort: 30 },
  { id: "inc.refund", parent: null, kind: "income", label: "cat.inc.refund", sort: 40 },
  { id: "inc.loot", parent: null, kind: "income", label: "cat.inc.loot", sort: 50 },
  { id: "inc.quest", parent: null, kind: "income", label: "cat.inc.quest", sort: 60 },
  { id: "inc.other", parent: null, kind: "income", label: "cat.inc.other", sort: 90 },
  { id: "exp.ah", parent: null, kind: "expense", label: "cat.exp.ah", sort: 110 },
  { id: "exp.npc", parent: null, kind: "expense", label: "cat.exp.npc", sort: 120 },
  { id: "exp.npc.items", parent: "exp.npc", kind: "expense", label: "cat.exp.npc.items", sort: 121 },
  { id: "exp.npc.training", parent: "exp.npc", kind: "expense", label: "cat.exp.npc.training", sort: 122 },
  { id: "exp.npc.mounts", parent: "exp.npc", kind: "expense", label: "cat.exp.npc.mounts", sort: 123 },
  { id: "exp.npc.repair", parent: "exp.npc", kind: "expense", label: "cat.exp.npc.repair", sort: 124 },
  { id: "exp.players", parent: null, kind: "expense", label: "cat.exp.players", sort: 130 },
  { id: "exp.postage", parent: null, kind: "expense", label: "cat.exp.postage", sort: 140 },
  { id: "exp.deposit", parent: null, kind: "expense", label: "cat.exp.deposit", sort: 150 },
  { id: "exp.deposit_lost", parent: null, kind: "expense", label: "cat.exp.deposit_lost", sort: 160 },
  { id: "exp.crafting", parent: null, kind: "expense", label: "cat.exp.crafting", sort: 170 },
  { id: "exp.other", parent: null, kind: "expense", label: "cat.exp.other", sort: 190 },
  { id: "xfer.gold", parent: null, kind: "transfer", label: "cat.xfer.gold", sort: 210 },
  { id: "xfer.items", parent: null, kind: "transfer", label: "cat.xfer.items", sort: 220 },
  { id: "special.pending", parent: null, kind: "special", label: "cat.special.pending", sort: 310 },
  { id: "special.unconfirmed", parent: null, kind: "special", label: "cat.special.unconfirmed", sort: 320 },
];

export function categoryById(id: string | null | undefined): CategoryDef | undefined {
  return CATEGORIES.find((c) => c.id === id);
}

/** The type a transaction takes when it is moved to a category (by hand or by a rule). */
export function typeForCategory(kind: CategoryKind, original: TxType): TxType {
  if (kind === "income") return "income";
  if (kind === "expense") return "expense";
  if (kind === "transfer") {
    return original === "income" || original === "transfer_in" ? "transfer_in" : "transfer_out";
  }
  return "neutral";
}

export interface Transaction {
  id: string;
  occurredAt: number | null;
  timePrecision: TimePrecision;
  characterKey: string | null;
  type: TxType;
  categoryId: string;
  itemId: number | null;
  itemName: string | null;
  quantity: number | null;
  unitValue: number | null;
  totalValue: number | null;
  origin: string | null;
  destination: string | null;
  counterparty: string | null;
  source: string;
  confidence: Confidence;
  status: TxStatus;
  dedupeKey: string | null;
  /** The event (or finance box) it came from. */
  rawRef: string;
  ruleId: string | null;
}

/** One stored event, as the database keeps it. */
export interface AccountingEvent {
  id: string;
  kind: string;
  characterKey: string | null;
  payload: LuaTable;
}

/** The money of one character on one day, per box (loot, vendorIn, ahOut...). */
export interface FinanceDay {
  characterKey: string;
  /** Days since 1970 (UTC), like the addon's DayIndex. */
  day: number;
  kinds: Record<string, number>;
}

export interface AccountingInput {
  events: AccountingEvent[];
  financeDays: FinanceDay[];
  /** Item id by exact name (the auction mail gives names only). Ambiguous names are left out. */
  idByName?: Map<string, number>;
  /** Your characters: key -> display name (for the other side of a transfer). */
  characters?: Map<string, string>;
}

const DAY = 86_400;

function num(v: LuaValue | undefined): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

function str(v: LuaValue | undefined): string | null {
  return typeof v === "string" && v !== "" ? v : null;
}

function positive(v: LuaValue | undefined): number | null {
  const n = num(v);
  return n !== null && n > 0 ? Math.round(n) : null;
}

interface ItemLine {
  id: number | null;
  q: number;
  n: string | null;
}

function items(value: LuaValue | undefined): ItemLine[] {
  const out: ItemLine[] = [];
  for (const raw of asList(value)) {
    if (raw && typeof raw === "object" && !Array.isArray(raw)) {
      const id = num(raw.id);
      out.push({ id: id !== null ? Math.floor(id) : null, q: Math.max(1, Math.floor(num(raw.q) ?? 1)), n: str(raw.n) });
    }
  }
  return out;
}

/** The finance box each precise source falls into (Data/Finance.lua classifies by the open window). */
type Box = "vendorOut" | "otherOut" | "otherIn" | "mailOut" | "mailIn" | "ahIn" | "ahOut";

interface Draft extends Omit<Transaction, "ruleId"> {
  box?: Box;
  /** The gold this explains in its box, when it is not its value (a sale's deposit comes back too). */
  boxAmount?: number;
}

/** The auction house keeps 5% of a sale (WoW: Forever, faction auction houses). */
export const AH_CUT = 0.05;

function base(id: string, event: AccountingEvent, t: number | null): Omit<Draft, "type" | "categoryId" | "source" | "confidence" | "status"> {
  return {
    id,
    occurredAt: t,
    timePrecision: "exact",
    characterKey: event.characterKey,
    itemId: null,
    itemName: null,
    quantity: null,
    unitValue: null,
    totalValue: null,
    origin: null,
    destination: null,
    counterparty: null,
    dedupeKey: null,
    rawRef: event.id,
  };
}

function unit(total: number | null, quantity: number | null): number | null {
  return total !== null && quantity && quantity > 0 ? Math.floor(total / quantity) : null;
}

function fromLedger(event: AccountingEvent, idByName: Map<string, number> | undefined): Draft[] {
  const e = event.payload;
  const t = num(e.t);
  const time = t === null ? null : Math.floor(t);
  const name = str(e.n);
  const itemId = num(e.id) ?? (name ? (idByName?.get(name) ?? null) : null);
  const quantity = Math.max(1, Math.floor(num(e.q) ?? 1));
  const common = {
    ...base(event.id, event, time),
    timePrecision: "mail_estimate" as const,
    itemId,
    itemName: name,
    quantity,
  };
  switch (str(e.k)) {
    case "sold": {
      let total = num(e.g);
      let confidence: Confidence = total === null ? "unknown" : "confirmed";
      let source = "ah_invoice";
      if (total !== null && total <= 0) {
        // Addon 0.9.2 and older: a commodity sale's invoice has its price as the "bid" and 0 as the
        // "buyout", and the addon took the 0: it saved minus the auction house cut. The cut is 5% of
        // the price, so the price is 20x the cut and what you got is 19x the cut.
        const cut = -total;
        total = cut > 0 ? Math.round((cut * (1 - AH_CUT)) / AH_CUT) : null;
        confidence = total === null ? "unknown" : "probable";
        source = "ah_invoice_repaired";
      }
      const deposit = positive(e.d) ?? 0;
      return [{
        ...common, type: "income", categoryId: "inc.ah", totalValue: total, unitValue: unit(total, quantity),
        counterparty: str(e.p), origin: "AH", source, confidence, status: "confirmed",
        box: "ahIn", boxAmount: (total ?? 0) + deposit,
      }];
    }
    case "bought": {
      let total = num(e.g);
      let source = "ah_invoice";
      if (total !== null && (total <= 0 || (total === quantity && quantity > 1))) {
        // Addon 0.9.2 and older: a commodity purchase's invoice saved the quantity as the price
        // (10 potions for 10 copper). The real price is unknown: the gold that left the character
        // for the auction house shows it (inferred).
        total = null;
        source = "ah_invoice_repaired";
      }
      return [{
        ...common, type: "expense", categoryId: "exp.ah", totalValue: total, unitValue: unit(total, quantity),
        destination: "AH", source, confidence: total === null ? "unknown" : "confirmed",
        status: total === null ? "unconfirmed" : "confirmed", box: "ahOut",
      }];
    }
    case "posted": {
      // The deposit is only a cost when it is lost (expired or cancelled): at posting it is held.
      const deposit = positive(e.d);
      if (deposit === null) return [];
      return [{
        ...common, timePrecision: "exact", type: "neutral", categoryId: "exp.deposit", totalValue: deposit,
        destination: "AH", source: "ah_post", confidence: "confirmed", status: "pending", box: "ahOut",
      }];
    }
    case "expired":
    case "cancelled": {
      // The deposit of the last post of this item (the mail does not say it): probable, or unknown.
      const deposit = positive(e.d);
      return [{
        ...common, type: "expense", categoryId: "exp.deposit_lost", totalValue: deposit, destination: "AH",
        source: "ah_invoice", confidence: deposit === null ? "unknown" : "probable",
        status: deposit === null ? "unconfirmed" : "confirmed",
      }];
    }
    default:
      return [];
  }
}

/** What the mail asks for a letter: this much for each attachment, and for a letter with none. */
const POSTAGE = 30;

/**
 * The postage of a letter you sent. Up to addon v0.21.25 the addon saved what the game calls the cost
 * of the letter, and in WoW: Forever that is the postage PLUS the gold in the letter: gold sent to an
 * alt showed as a postage expense of the same amount. A newer addon saves the postage alone.
 */
function postageOf(saved: number | null, gold: number | null, attachments: number): number | null {
  if (saved === null || gold === null) return saved;
  const usual = POSTAGE * Math.max(1, attachments);
  if (saved === usual) return saved; // the postage alone
  if (saved - gold === usual) return usual; // the postage with the gold in it
  if (saved > gold) return saved - gold; // another rate, and more than the gold: the gold is in it
  return saved;
}

function fromMoney(event: AccountingEvent, characters: Map<string, string> | undefined): Draft[] {
  const e = event.payload;
  const t = num(e.t);
  const time = t === null ? null : Math.floor(t);
  const alt = str(e.alt);
  const other = str(e.p);
  const altName = alt ? (characters?.get(alt) ?? other) : null;
  const me = event.characterKey;
  const out: Draft[] = [];
  const line = (suffix: string): Omit<Draft, "type" | "categoryId" | "source" | "confidence" | "status"> =>
    base(`${event.id}:${suffix}`, event, time);
  const first = (list: ItemLine[]): Pick<Draft, "itemId" | "itemName" | "quantity"> => {
    if (list.length === 0) return { itemId: null, itemName: null, quantity: null };
    return { itemId: list[0].id, itemName: list[0].n, quantity: list.reduce((s, i) => s + i.q, 0) };
  };
  const gold = positive(e.g);
  const paid = positive(e.o);

  switch (str(e.k)) {
    case "trade": {
      const given = items(e.gi);
      const received = items(e.ri);
      if (gold !== null) {
        out.push(alt
          ? { ...line("in"), type: "transfer_in", categoryId: "xfer.gold", totalValue: gold, origin: altName, destination: me,
            counterparty: other, source: "trade", confidence: "confirmed", status: "confirmed", box: "otherIn",
            dedupeKey: `xfer:${alt}:${me}:${gold}` }
          : { ...line("in"), ...first(given), type: "income", categoryId: given.length > 0 ? "inc.players" : "inc.other",
            totalValue: gold, counterparty: other, origin: other, source: "trade", confidence: "confirmed",
            status: "confirmed", box: "otherIn" });
      }
      if (paid !== null) {
        out.push(alt
          ? { ...line("out"), type: "transfer_out", categoryId: "xfer.gold", totalValue: paid, origin: me, destination: altName,
            counterparty: other, source: "trade", confidence: "confirmed", status: "confirmed", box: "otherOut",
            dedupeKey: `xfer:${me}:${alt}:${paid}` }
          : { ...line("out"), ...first(received), type: "expense", categoryId: received.length > 0 ? "exp.players" : "exp.other",
            totalValue: paid, counterparty: other, destination: other, source: "trade", confidence: "confirmed",
            status: "confirmed", box: "otherOut" });
      }
      return out;
    }
    case "npcBuy": {
      const sub = str(e.sub) ?? "item";
      const category = sub === "repair" ? "exp.npc.repair" : sub === "training" ? "exp.npc.training"
        : sub === "mount" ? "exp.npc.mounts" : "exp.npc.items";
      const quantity = num(e.q);
      const itemId = num(e.id);
      return [{
        ...line("out"), type: "expense", categoryId: category, totalValue: paid, itemId, itemName: str(e.n),
        quantity: quantity === null ? null : Math.floor(quantity), unitValue: unit(paid, quantity), counterparty: other,
        destination: "NPC", source: "merchant_hook", confidence: paid === null ? "unknown" : "confirmed",
        status: "confirmed", box: sub === "training" ? "otherOut" : "vendorOut",
      }];
    }
    case "mailSent": {
      const sent = items(e.items);
      if (paid !== null) {
        out.push(alt
          ? { ...line("gold"), type: "transfer_out", categoryId: "xfer.gold", totalValue: paid, origin: me, destination: altName,
            counterparty: other, source: "mail", confidence: "confirmed", status: "confirmed", box: "mailOut",
            dedupeKey: `xfer:${me}:${alt}:${paid}` }
          : { ...line("gold"), type: "expense", categoryId: "exp.other", totalValue: paid, counterparty: other,
            destination: other, source: "mail", confidence: "confirmed", status: "confirmed", box: "mailOut" });
      }
      const postage = postageOf(positive(e.d), paid, sent.length);
      if (postage !== null && postage > 0) {
        out.push({ ...line("postage"), type: "expense", categoryId: "exp.postage", totalValue: postage, counterparty: other,
          destination: "mail", source: "mail", confidence: "confirmed", status: "confirmed", box: "mailOut" });
      }
      if (alt && sent.length > 0) {
        out.push({ ...line("items"), ...first(sent), type: "transfer_out", categoryId: "xfer.items", origin: me,
          destination: altName, counterparty: other, source: "mail", confidence: "confirmed", status: "confirmed" });
      }
      return out;
    }
    case "mailTaken": {
      const received = items(e.ri);
      if (gold !== null) {
        if (alt) {
          out.push({ ...line("gold"), type: "transfer_in", categoryId: "xfer.gold", totalValue: gold, origin: altName,
            destination: me, counterparty: other, source: "mail", confidence: "confirmed", status: "confirmed", box: "mailIn",
            dedupeKey: `xfer:${alt}:${me}:${gold}` });
        } else if (str(e.sub) === "refund") {
          // Your bid came back: it was never spent, so it is neither income nor expense.
          out.push({ ...line("gold"), type: "neutral", categoryId: "inc.refund", totalValue: gold, origin: "AH",
            source: "mail", confidence: "confirmed", status: "confirmed", box: "mailIn" });
        } else {
          out.push({ ...line("gold"), type: "income", categoryId: "inc.other", totalValue: gold, origin: other,
            counterparty: other, source: "mail", confidence: "confirmed", status: "confirmed", box: "mailIn" });
        }
      }
      const cod = positive(e.cod) ?? (positive(e.o));
      if (cod !== null) {
        out.push({ ...line("cod"), ...first(received), type: alt ? "transfer_out" : "expense",
          categoryId: alt ? "xfer.gold" : "exp.players", totalValue: cod, counterparty: other, destination: other,
          source: "mail", confidence: "confirmed", status: "confirmed", box: "mailOut" });
      }
      if (alt && received.length > 0) {
        out.push({ ...line("items"), ...first(received), type: "transfer_in", categoryId: "xfer.items", origin: altName,
          destination: me, counterparty: other, source: "mail", confidence: "confirmed", status: "confirmed" });
      }
      return out;
    }
    default:
      return [];
  }
}

/** Finance boxes that become transactions (what is left of them), and how. */
const FINANCE_BOXES: Record<string, { type: TxType; category: string }> = {
  loot: { type: "income", category: "inc.loot" },
  questIn: { type: "income", category: "inc.quest" },
  vendorIn: { type: "income", category: "inc.npc" },
  mailIn: { type: "income", category: "inc.other" },
  otherIn: { type: "income", category: "inc.other" },
  vendorOut: { type: "expense", category: "exp.npc" },
  mailOut: { type: "expense", category: "exp.other" },
  otherOut: { type: "expense", category: "exp.other" },
  // Auction gold no invoice explains (rule 1): sales and purchases the addon did not see.
  ahIn: { type: "income", category: "inc.ah" },
  ahOut: { type: "expense", category: "exp.ah" },
};

/** The boxes gold leaves through. The addon picks one by the window it believes is open. */
const OUT_BOXES = ["vendorOut", "otherOut", "mailOut", "ahOut"];

interface DayAmount {
  day: number;
  amount: number;
}

/** The gold one precise transaction explains: its day, how much is still unexplained, and its draft. */
interface Credit extends DayAmount {
  draft: number;
  box: string;
}

/** Gold of one finance box on one day that no precise transaction explained yet. */
interface BoxGold extends DayAmount {
  box: string;
}

/** A purchase whose letter was read late: gold that left its own box up to this many days before. */
const EARLIER_DAYS = 3;

/**
 * Which gold of an OUT box may pay a precise purchase, tried in this order. Gold leaves when you
 * pay: a purchase is paid by gold of its own day (the addon and the app can cut the day at another
 * hour: the day next to it too), from its own box or, when the addon filed it by a window it only
 * believed was open, from another OUT box. Never by gold of a far day: before (13/11/2026) each box
 * was matched oldest first across every day, so one purchase that never took gold (see falseDrafts)
 * took the gold of the next day, that day's purchases took the day after's, and the gold of the
 * wrong-box days stayed as "other expenses": counted twice.
 */
const OUT_STEPS: Array<(credit: Credit, gold: BoxGold, own: boolean) => boolean> = [
  (c, g, own) => own && g.day === c.day,
  (c, g, own) => !own && g.day === c.day,
  (c, g, own) => own && Math.abs(g.day - c.day) === 1,
  (c, g, own) => !own && Math.abs(g.day - c.day) === 1,
  (c, g, own) => own && c.day - g.day >= 2 && c.day - g.day <= EARLIER_DAYS,
];

interface FinanceMatch {
  /** "character|day|box" -> the gold of that box no precise source explains. */
  left: Map<string, number>;
  /** Draft index -> the gold of that precise transaction no box had. */
  unexplained: Map<number, number>;
  /** "character|day" of every day the addon kept a money record for. */
  tracked: Set<string>;
}

/**
 * Matches the precise transactions with the gold of the finance boxes.
 *
 * Gold that left is counted once. The addon files each drop of gold in a box by the window it thinks
 * is open, and it can be wrong (a trainer paid while it still believed the mailbox was open: the gold
 * went to "mailOut", the purchase itself says "otherOut"). So a precise purchase its own box has no
 * gold for pays the gold left in another OUT box of the same character on that day (or the day next
 * to it): OUT_STEPS.
 * Gold that came in is matched in its own box, oldest first, across days: a sale you read and did not
 * collect yet has no gold in any box until you take it, and must not hide the loot of the day.
 */
function financeLeft(drafts: Draft[], days: FinanceDay[]): FinanceMatch {
  const precise = new Map<string, Credit[]>();
  drafts.forEach((d, draft) => {
    const amount = d.boxAmount ?? d.totalValue;
    if (!d.box || d.occurredAt === null || amount === null || !(amount > 0) || !d.characterKey) return;
    const key = `${d.characterKey}|${d.box}`;
    let list = precise.get(key);
    if (!list) precise.set(key, (list = []));
    list.push({ day: Math.floor(d.occurredAt / DAY), amount, draft, box: d.box });
  });
  const boxes = new Map<string, DayAmount[]>();
  const tracked = new Set<string>();
  for (const f of days) {
    tracked.add(`${f.characterKey}|${f.day}`);
    for (const [box, amount] of Object.entries(f.kinds)) {
      if (!(box in FINANCE_BOXES) || typeof amount !== "number" || !(amount > 0)) continue;
      const key = `${f.characterKey}|${box}`;
      let list = boxes.get(key);
      if (!list) boxes.set(key, (list = []));
      list.push({ day: f.day, amount });
    }
  }
  const byDay = (a: DayAmount, b: DayAmount): number => a.day - b.day;
  const leftInBox = new Map<string, DayAmount[]>(); // box gold nothing explained
  const leftPrecise = new Map<string, Credit[]>(); // precise gold no box had
  const outOf = new Map<string, { credits: Credit[]; gold: BoxGold[] }>(); // character -> its OUT side
  for (const key of new Set([...boxes.keys(), ...precise.keys()])) {
    const at = key.lastIndexOf("|");
    const character = key.slice(0, at);
    const box = key.slice(at + 1);
    const finance = [...(boxes.get(key) ?? [])].sort(byDay).map((f) => ({ ...f }));
    const paid = [...(precise.get(key) ?? [])].sort(byDay).map((c) => ({ ...c }));
    if (OUT_BOXES.includes(box)) {
      // Matched below, with the other OUT boxes of the character (the same objects are in both lists).
      let side = outOf.get(character);
      if (!side) outOf.set(character, (side = { credits: [], gold: [] }));
      const gold: BoxGold[] = finance.map((f) => ({ ...f, box }));
      side.credits.push(...paid);
      side.gold.push(...gold);
      leftInBox.set(key, gold);
      leftPrecise.set(key, paid);
      continue;
    }
    // Gold that came in: both sides in day order, oldest first, also across days.
    const credits: Credit[] = [];
    const waiting: DayAmount[] = [];
    let i = 0;
    for (const f of finance) {
      while (i < paid.length && paid[i].day <= f.day) credits.push(paid[i++]);
      waiting.push(f);
      settle(credits, waiting);
    }
    while (i < paid.length) credits.push(paid[i++]);
    settle(credits, waiting);
    leftInBox.set(key, waiting);
    leftPrecise.set(key, credits);
  }
  // Gold that left: each purchase with the gold of its own day (OUT_STEPS).
  for (const side of outOf.values()) {
    side.credits.sort(byDay);
    side.gold.sort(byDay);
    for (const step of OUT_STEPS) {
      for (const credit of side.credits) {
        if (credit.amount <= 0) continue;
        for (const gold of side.gold) {
          if (gold.amount <= 0 || !step(credit, gold, gold.box === credit.box)) continue;
          const take = Math.min(credit.amount, gold.amount);
          credit.amount -= take;
          gold.amount -= take;
          if (credit.amount <= 0) break;
        }
      }
    }
  }
  const left = new Map<string, number>();
  for (const [key, waiting] of leftInBox) {
    const at = key.lastIndexOf("|");
    const character = key.slice(0, at);
    const box = key.slice(at + 1);
    for (const w of waiting) {
      const amount = Math.round(w.amount);
      const where = `${character}|${w.day}|${box}`;
      if (amount > 0) left.set(where, (left.get(where) ?? 0) + amount);
    }
  }
  const unexplained = new Map<number, number>();
  for (const credits of leftPrecise.values()) {
    for (const credit of credits) {
      const amount = Math.round(credit.amount);
      if (amount > 0) unexplained.set(credit.draft, (unexplained.get(credit.draft) ?? 0) + amount);
    }
  }
  return { left, unexplained, tracked };
}

/** Takes gold from both lists, first with first, until one is empty (an emptied entry leaves its list). */
function settle(credits: DayAmount[], waiting: DayAmount[]): void {
  while (credits.length > 0 && waiting.length > 0) {
    const take = Math.min(credits[0].amount, waiting[0].amount);
    credits[0].amount -= take;
    waiting[0].amount -= take;
    if (credits[0].amount <= 0) credits.shift();
    if (waiting[0].amount <= 0) waiting.shift();
  }
}

/** The same auction house letter read again: this far apart at most (seconds), and more than the addon's own 5. */
const TWIN_MAX_SECONDS = 600;
const TWIN_MIN_SECONDS = 5;

/**
 * Precise transactions that are false, found with the money record (13/11/2026: the Panel showed a
 * loss with gold in the bags). Returns the drafts to leave out, and the ones whose value is lower.
 *
 *  1. A purchase at an NPC that took no gold. Up to addon v0.21.25 a click on "Train" (or "Buy") that
 *     did nothing (no gold for it) was saved as a purchase when any other gold left next. Those stay
 *     in the saved history. On a day the addon kept a money record for, a purchase no OUT box has
 *     gold for did not happen: it is left out (partly paid: its value is what the gold explains).
 *  2. The same auction house letter counted twice. Up to addon v0.21.31 a letter read again a few
 *     seconds later, with the mailbox left open, counted again (same item, units and gold, 5 to 600
 *     seconds apart; never two letters with two different buyers). The second one is left out, but
 *     only while the character has that much auction gold no box explains: two real sales of the
 *     same lot, both collected, are both kept.
 */
function falseDrafts(drafts: Draft[], match: FinanceMatch): { dropped: Set<number>; lower: Map<number, number> } {
  const dropped = new Set<number>();
  const lower = new Map<number, number>();
  const trackedNear = (character: string, day: number): boolean =>
    match.tracked.has(`${character}|${day}`) || match.tracked.has(`${character}|${day - 1}`) || match.tracked.has(`${character}|${day + 1}`);
  drafts.forEach((d, i) => {
    const missing = match.unexplained.get(i) ?? 0;
    if (d.source !== "merchant_hook" || missing <= 0 || d.totalValue === null || !d.characterKey || d.occurredAt === null) return;
    if (!trackedNear(d.characterKey, Math.floor(d.occurredAt / DAY))) return; // no money record then: keep it
    const paid = d.totalValue - missing;
    if (paid < 1) dropped.add(i);
    else lower.set(i, paid);
  });
  // The auction gold of each character no box explains: what doubled letters may take out.
  const pool = new Map<string, number>();
  drafts.forEach((d, i) => {
    if (!d.box || !d.characterKey || !(d.box === "ahIn" || d.box === "ahOut")) return;
    const key = `${d.characterKey}|${d.box}`;
    pool.set(key, (pool.get(key) ?? 0) + (match.unexplained.get(i) ?? 0));
  });
  const letters = new Map<string, number[]>();
  drafts.forEach((d, i) => {
    if (!d.source.startsWith("ah_invoice") || !d.characterKey || d.occurredAt === null || d.totalValue === null) return;
    if (d.box !== "ahIn" && d.box !== "ahOut") return;
    const key = `${d.characterKey}|${d.box}|${d.itemId ?? d.itemName}|${d.quantity}|${d.totalValue}`;
    let list = letters.get(key);
    if (!list) letters.set(key, (list = []));
    list.push(i);
  });
  for (const list of letters.values()) {
    list.sort((a, b) => (drafts[a].occurredAt as number) - (drafts[b].occurredAt as number));
    let last = list[0];
    for (const i of list.slice(1)) {
      const a = drafts[last];
      const b = drafts[i];
      const apart = (b.occurredAt as number) - (a.occurredAt as number);
      const twoBuyers = a.counterparty !== null && b.counterparty !== null && a.counterparty !== b.counterparty;
      const key = `${b.characterKey}|${b.box}`;
      const amount = b.boxAmount ?? (b.totalValue as number);
      if (apart > TWIN_MIN_SECONDS && apart <= TWIN_MAX_SECONDS && !twoBuyers && (pool.get(key) ?? 0) >= amount - 1) {
        dropped.add(i);
        pool.set(key, (pool.get(key) ?? 0) - amount);
        // The letter read a third time is the twin of the first one too: `last` stays.
      } else {
        last = i;
      }
    }
  }
  return { dropped, lower };
}

export function buildTransactions(input: AccountingInput): Transaction[] {
  const drafts: Draft[] = [];
  for (const event of input.events) {
    if (event.kind === "ledger") drafts.push(...fromLedger(event, input.idByName));
    else if (event.kind === "money") drafts.push(...fromMoney(event, input.characters));
  }

  const match = financeLeft(drafts, input.financeDays);
  const rest = match.left;
  const { dropped, lower } = falseDrafts(drafts, match);
  const out: Transaction[] = [];
  drafts.forEach(({ box: _box, boxAmount: _amount, ...d }, i) => {
    if (dropped.has(i)) return;
    const value = lower.get(i);
    out.push(value === undefined ? { ...d, ruleId: null }
      : { ...d, totalValue: value, unitValue: unit(value, d.quantity), confidence: "probable", ruleId: null });
  });
  for (const f of input.financeDays) {
    for (const [box, how] of Object.entries(FINANCE_BOXES)) {
      const left = rest.get(`${f.characterKey}|${f.day}|${box}`) ?? 0;
      if (left <= 0) continue;
      out.push({
        id: `fin:${f.characterKey}:${f.day}:${box}`,
        occurredAt: f.day * DAY,
        timePrecision: "day",
        characterKey: f.characterKey,
        type: how.type,
        categoryId: how.category,
        itemId: null,
        itemName: null,
        quantity: null,
        unitValue: null,
        totalValue: left,
        origin: null,
        destination: null,
        counterparty: null,
        source: "finance_delta",
        confidence: "inferred",
        status: "confirmed",
        dedupeKey: null,
        rawRef: `finance:${f.characterKey}:${f.day}:${box}`,
        ruleId: null,
      });
    }
  }
  out.sort((a, b) => (a.occurredAt ?? 0) - (b.occurredAt ?? 0) || a.id.localeCompare(b.id));
  return out;
}

/** A rule of the user: "transactions whose <field> is <value> go to <category>". */
export interface CategoryRule {
  id: number;
  field: "item_name" | "item_id" | "counterparty" | "category";
  value: string;
  categoryId: string;
}

export function ruleMatches(rule: CategoryRule, tx: Transaction): boolean {
  const value = rule.value.trim().toLowerCase();
  if (value === "") return false;
  switch (rule.field) {
    case "item_name": return (tx.itemName ?? "").toLowerCase() === value;
    case "item_id": return tx.itemId !== null && String(tx.itemId) === value;
    case "counterparty": return (tx.counterparty ?? "").toLowerCase() === value;
    case "category": return tx.categoryId.toLowerCase() === value;
    default: return false;
  }
}

/**
 * Rules, then manual changes (a manual change always wins). Transfers between alts and
 * finance leftovers are moved by hand only: a rule never turns a transfer into profit.
 */
export function applyClassification(
  txs: Transaction[],
  rules: CategoryRule[],
  overrides: Map<string, string>,
): Transaction[] {
  return txs.map((tx) => {
    let next = tx;
    if (tx.type !== "transfer_in" && tx.type !== "transfer_out") {
      const rule = rules.find((r) => ruleMatches(r, tx));
      const category = rule ? categoryById(rule.categoryId) : undefined;
      if (rule && category && category.id !== tx.categoryId) {
        next = { ...next, categoryId: category.id, type: typeForCategory(category.kind, tx.type), ruleId: `rule:${rule.id}` };
      }
    }
    const manual = overrides.get(tx.id);
    const category = manual ? categoryById(manual) : undefined;
    if (category) {
      next = { ...next, categoryId: category.id, type: typeForCategory(category.kind, tx.type), status: "reclassified", ruleId: "manual" };
    }
    return next;
  });
}

/** Counts for profit: income and expense only (transfers and neutral moves are not profit). */
export function isProfitType(type: TxType): boolean {
  return type === "income" || type === "expense";
}
