/**
 * An item name in the color of its quality (grey, white, green, blue, purple, orange), with a
 * tooltip like the game's when the mouse (or the keyboard focus) is on it: the name, binding,
 * slot and type, levels, vendor price, and what Auction Detonator knows (price now, typical, sold,
 * how many you own). Every list of the app uses it.
 */
import { useEffect, useRef, useState, type JSX } from "react";
import { createPortal } from "react-dom";
import type { ItemIndex, ItemTooltip } from "../../common/api";
import { Money } from "./components";
import { useApp } from "./context";
import type { TextKey } from "./i18n";

let index: ItemIndex | null = null;
let loading: Promise<ItemIndex> | null = null;
let loadedFor = -1;
const listeners = new Set<() => void>();

/** The item index, loaded once (and again when new data comes in: new names). */
export function useItemIndex(): ItemIndex | null {
  const { dataVersion } = useApp();
  const [, setTick] = useState(0);
  useEffect(() => {
    const changed = (): void => setTick((n) => n + 1);
    listeners.add(changed);
    if (loadedFor !== dataVersion && !loading) {
      loading = window.apedo.itemIndex().then((i) => {
        index = i;
        loadedFor = dataVersion;
        loading = null;
        for (const l of listeners) l();
        return i;
      }).catch(() => {
        loading = null;
        return index as ItemIndex;
      });
    }
    return () => {
      listeners.delete(changed);
    };
  }, [dataVersion]);
  return index;
}

/** The id of an item from its id or its name. */
export function itemIdOf(idx: ItemIndex | null, id: number | null | undefined, name: string | null | undefined): number | null {
  if (id) return id;
  if (!idx || !name) return null;
  const lower = name.toLowerCase();
  // Random suffixes ("Pathfinder Shoulder Pads of the Physician") belong to the base item.
  return idx.byName[lower] ?? idx.byName[lower.replace(/ of (the )?[^ ]+$/, "")] ?? null;
}

const TIP_DELAY_MS = 180;

export function ItemName({ id, name, fallback = "—" }: { id?: number | null; name?: string | null; fallback?: string }): JSX.Element {
  const idx = useItemIndex();
  const itemId = itemIdOf(idx, id, name);
  const quality = itemId !== null && idx ? idx.quality[itemId] ?? 1 : 1;
  const [anchor, setAnchor] = useState<DOMRect | null>(null);
  const timer = useRef<number | null>(null);
  const text = name ?? (itemId ? `#${itemId}` : fallback);

  const show = (el: HTMLElement): void => {
    if (itemId === null) return;
    if (timer.current) window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setAnchor(el.getBoundingClientRect()), TIP_DELAY_MS);
  };
  const hide = (): void => {
    if (timer.current) window.clearTimeout(timer.current);
    timer.current = null;
    setAnchor(null);
  };
  useEffect(() => () => {
    if (timer.current) window.clearTimeout(timer.current);
  }, []);

  return (
    <span className={`item q${quality}`} data-item={itemId ?? undefined} title={itemId === null ? text : undefined}
      onMouseEnter={(e) => show(e.currentTarget)} onMouseLeave={hide}
      onFocus={(e) => show(e.currentTarget)} onBlur={hide}>
      {text}
      {anchor && itemId !== null && createPortal(<Tip itemId={itemId} anchor={anchor} />, document.getElementById("main") ?? document.body)}
    </span>
  );
}

const BIND: Record<number, TextKey> = { 1: "it.bind.1", 2: "it.bind.2", 3: "it.bind.3", 4: "it.bind.4" };

function Tip({ itemId, anchor }: { itemId: number; anchor: DOMRect }): JSX.Element | null {
  const { t } = useApp();
  const [tip, setTip] = useState<ItemTooltip | null | undefined>(undefined);
  const box = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ left: number; top: number }>({ left: anchor.right + 12, top: anchor.top });

  useEffect(() => {
    let alive = true;
    void window.apedo.itemTooltip(itemId).then((r) => {
      if (alive) setTip(r);
    }).catch(() => setTip(null));
    return () => {
      alive = false;
    };
  }, [itemId]);

  useEffect(() => {
    const el = box.current;
    if (!el) return;
    const w = el.offsetWidth;
    const h = el.offsetHeight;
    let left = anchor.right + 12;
    if (left + w > window.innerWidth - 8) left = Math.max(8, anchor.left - w - 12);
    const top = Math.min(Math.max(8, anchor.top - 4), window.innerHeight - h - 8);
    setPos({ left, top });
  }, [tip, anchor]);

  if (tip === null) return null;
  const sub = tip ? (`it.sub.${tip.classId}.${tip.subclassId}` as TextKey) : null;
  const subText = sub ? t(sub) : "";
  const cls = tip ? t(`it.class.${tip.classId}` as TextKey) : "";
  const typeText = subText && subText !== sub ? subText : cls && !cls.startsWith("it.class.") ? cls : "";
  const slot = tip && tip.inventoryType > 0 ? t(`it.inv.${tip.inventoryType}` as TextKey) : "";

  return (
    <div ref={box} className="item-tip" role="tooltip" style={{ left: pos.left, top: pos.top }}>
      {!tip ? (
        <div className="hint">{t("it.loading")}</div>
      ) : (
        <>
          <div className={`item-tip-name q${tip.quality}`}>{tip.localName ?? tip.name}</div>
          {tip.localName && tip.localName !== tip.name && <div className="item-tip-faint">{tip.name}</div>}
          {tip.bonding > 0 && BIND[tip.bonding] && <div>{t(BIND[tip.bonding])}</div>}
          {(slot && !slot.startsWith("it.inv.")) || typeText ? (
            <div className="item-tip-row"><span>{slot.startsWith("it.inv.") ? "" : slot}</span><span>{typeText}</span></div>
          ) : null}
          {tip.itemLevel > 1 && (tip.classId === 2 || tip.classId === 4) && <div className="item-tip-gold">{t("it.itemLevel", { level: tip.itemLevel })}</div>}
          {tip.requiredLevel > 1 && <div>{t("it.requires", { level: tip.requiredLevel })}</div>}
          {tip.flavor && <div className="item-tip-flavor">"{tip.flavor}"</div>}
          {tip.stack > 1 && <div className="item-tip-faint">{t("it.stack", { count: tip.stack })}</div>}
          {tip.sellPrice > 0 && <div className="item-tip-row"><span>{t("it.sell")}</span><Money copper={tip.sellPrice} /></div>}
          <div className="item-tip-sep">Auction Detonator</div>
          <div className="item-tip-row"><span>{t("it.ah.now")}</span>{tip.prices.now !== null ? <Money copper={tip.prices.now} /> : <span>—</span>}</div>
          {tip.prices.typical7 !== null && <div className="item-tip-row"><span>{t("it.ah.typical")}</span><Money copper={tip.prices.typical7} /></div>}
          {tip.prices.sold7 !== null && (
            <div className="item-tip-row"><span>{t("it.ah.sold", { units: tip.prices.soldUnits7 })}</span><Money copper={tip.prices.sold7} /></div>
          )}
          {tip.vendorBuy !== null && <div className="item-tip-row"><span>{t("it.vendorBuy")}</span><Money copper={tip.vendorBuy} /></div>}
          {tip.owned > 0 && <div className="item-tip-row"><span>{t("it.owned")}</span><span>{tip.owned.toLocaleString()}</span></div>}
        </>
      )}
    </div>
  );
}
