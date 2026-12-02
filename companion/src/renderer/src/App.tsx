/**
 * The shell: menu on the left (grouped by module), top bar (Ctrl+K palette, sync state), content.
 * Shortcuts: Ctrl+1..9 open the menu items in order, Ctrl+, opens Settings, Ctrl+K the palette.
 */
import { useCallback, useEffect, useMemo, useRef, useState, type JSX } from "react";
import type { TxFilter } from "../../common/api";
import { useApp } from "./context";
import type { TextKey } from "./i18n";
import { Icon } from "./icons";
import { TorpedoMark, Wordmark } from "./Logo";
import { CURRENT_PHASE, visibleModules, type ModuleId } from "./modules";
import { Dashboard } from "./pages/Dashboard";
import { Diagnostics } from "./pages/Diagnostics";
import { AdminPage } from "./pages/Admin";
import { Alerts } from "./pages/Alerts";
import { Auctions } from "./pages/Auctions";
import { Disenchant } from "./pages/Disenchant";
import { GoblinManager } from "./pages/GoblinManager";
import { Search } from "./pages/Search";
import { Inventory } from "./pages/Inventory";
import { Lists } from "./pages/Lists";
import { ErrorBoundary } from "./ErrorBoundary";
import { Placeholder } from "./pages/Placeholder";
import { Professions } from "./pages/Professions";
import { Reports } from "./pages/Reports";
import { Transactions } from "./pages/Transactions";
import { Updates } from "./pages/Updates";
import { SettingsPage, type SettingsJump } from "./pages/Settings";
import { LanguagePicker, ServerPicker } from "./ServerPicker";
import { DonateDialog } from "./Donate";
import { PhoneAppDialog } from "./PhoneApp";

interface Command {
  id: string;
  label: string;
  icon: string;
  shortcut?: string;
  run(): void;
}

function Palette({ commands, onClose }: { commands: Command[]; onClose(): void }): JSX.Element {
  const { t } = useApp();
  const [query, setQuery] = useState("");
  const [index, setIndex] = useState(0);
  const input = useRef<HTMLInputElement>(null);
  const shown = commands.filter((c) => c.label.toLowerCase().includes(query.trim().toLowerCase()));

  useEffect(() => input.current?.focus(), []);

  const run = (command: Command | undefined): void => {
    if (!command) return;
    onClose();
    command.run();
  };

  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="palette" role="dialog" aria-modal="true" aria-label={t("top.search")}
        onMouseDown={(e) => e.stopPropagation()}>
        <input
          ref={input}
          value={query}
          placeholder={t("palette.placeholder")}
          aria-label={t("palette.placeholder")}
          onChange={(e) => {
            setQuery(e.target.value);
            setIndex(0);
          }}
          onKeyDown={(e) => {
            if (e.key === "Escape") onClose();
            else if (e.key === "ArrowDown") setIndex((i) => Math.min(i + 1, shown.length - 1));
            else if (e.key === "ArrowUp") setIndex((i) => Math.max(i - 1, 0));
            else if (e.key === "Enter") run(shown[index]);
          }}
        />
        {shown.length === 0 && <p className="hint" style={{ padding: "6px 16px" }}>{t("palette.empty")}</p>}
        <ul role="listbox" aria-label={t("top.search")} hidden={shown.length === 0}>
          {shown.map((command, i) => (
            <li key={command.id} role="none">
              <button role="option" aria-selected={i === index} onMouseEnter={() => setIndex(i)}
                onClick={() => run(command)}>
                <Icon name={command.icon} size={16} />
                {command.label}
                {command.shortcut && <span className="shortcut">{command.shortcut}</span>}
              </button>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}

/** The addon was just installed: the game takes it on a /reload. */
function ReloadAsk({ folders, onClose }: { folders: string[]; onClose(): void }): JSX.Element {
  const { t } = useApp();
  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="dialog" role="alertdialog" aria-modal="true" aria-labelledby="reload-title" aria-describedby="reload-text"
        onMouseDown={(e) => e.stopPropagation()} onKeyDown={(e) => { if (e.key === "Escape") onClose(); }}>
        <h2 id="reload-title">{t("up.reload.title")}</h2>
        <p id="reload-text">{t("up.reload.text")}</p>
        <p className="reload-command"><kbd>/reload</kbd></p>
        <p className="hint">{t("up.reload.where", { folders: folders.join(", ") })}</p>
        <div className="row" style={{ justifyContent: "flex-end", marginTop: 14 }}>
          <button className="button primary" autoFocus onClick={onClose}>{t("up.reload.ok")}</button>
        </div>
      </div>
    </div>
  );
}

/** Every shortcut of the app, in one dialog (F1). */
function Shortcuts({ onClose }: { onClose(): void }): JSX.Element {
  const { t } = useApp();
  const rows: Array<[string, TextKey]> = [
    ["Ctrl+K", "keys.palette"],
    ["Ctrl+1 … Ctrl+9", "keys.screens"],
    ["Ctrl+,", "keys.settings"],
    ["Ctrl+Shift+S", "keys.sync"],
    ["F1", "keys.help"],
    ["Esc", "keys.close"],
    ["Alt+←", "keys.back"],
    ["Tab / Shift+Tab", "keys.tab"],
  ];
  return (
    <div className="overlay" role="presentation" onMouseDown={onClose}>
      <div className="dialog" role="dialog" aria-modal="true" aria-label={t("keys.title")} onMouseDown={(e) => e.stopPropagation()}
        onKeyDown={(e) => { if (e.key === "Escape") onClose(); }}>
        <h2>{t("keys.title")}</h2>
        <table className="table kv">
          <tbody>
            {rows.map(([key, text]) => <tr key={key}><td><kbd>{key}</kbd></td><td>{t(text)}</td></tr>)}
          </tbody>
        </table>
        <div className="row" style={{ justifyContent: "flex-end", marginTop: 14 }}>
          <button className="button" autoFocus onClick={onClose}>{t("tx.close")}</button>
        </div>
      </div>
    </div>
  );
}

export function App(): JSX.Element {
  const { settings, update, t, sync, setSync, license, admin, updatesWaiting, reloadAsk, setReloadAsk } = useApp();
  // The Goblin Manager needs the cloud: without it the menu does not show it at all.
  const goblin = license?.cloud === true;
  const MODULES = useMemo(() => visibleModules(admin, goblin), [admin, goblin]);
  const [donate, setDonate] = useState(false);
  const [phoneApp, setPhoneApp] = useState(false);
  // After the /reload window, an "update everything" goes on with the app itself.
  const [afterReload, setAfterReload] = useState<(() => void) | null>(null);
  const [active, setActive] = useState<ModuleId>("dashboard");
  const [palette, setPalette] = useState(false);
  const [help, setHelp] = useState(false);
  const [scopeN, setScopeN] = useState(0);
  const syncNow = useCallback(async () => {
    setSync(await window.apedo.syncNow());
  }, [setSync]);
  // A number on one screen opens the transactions behind it: the filter goes with the move.
  const [txFilter, setTxFilter] = useState<{ n: number; filter: Partial<TxFilter> }>({ n: 0, filter: {} });
  // A pill of the top bar opens Settings on a tab and a part of it (pages/Settings.tsx).
  const [settingsJump, setSettingsJump] = useState<SettingsJump | null>(null);
  const settingsJumped = useCallback(() => setSettingsJump(null), []);
  // The item an Auction house page opens with (the Painel's heatmap sends one).
  const [searchFocus, setSearchFocus] = useState<{ n: number; itemId: number | null }>({ n: 0, itemId: null });
  const navigate = useCallback((id: ModuleId, filter?: Partial<TxFilter>) => {
    if (id === "search") setSearchFocus((f) => ({ n: f.n + 1, itemId: filter?.itemId ?? null }));
    else if (filter) setTxFilter((f) => ({ n: f.n + 1, filter }));
    setActive(id);
  }, []);
  // Unread alerts on the menu; a clicked Windows notification opens its screen.
  const [unread, setUnread] = useState(0);
  useEffect(() => {
    const refresh = (): void => void window.apedo.alerts().then((s) => setUnread(s.unread));
    refresh();
    const stopAlerts = window.apedo.onAlerts(refresh);
    const stopNav = window.apedo.onNavigate((screen) => {
      if (MODULES.some((m) => m.id === screen)) setActive(screen as ModuleId);
    });
    return () => {
      stopAlerts();
      stopNav();
    };
  }, [active, MODULES]);

  const commands = useMemo<Command[]>(() => {
    const list: Command[] = MODULES.map((m, i) => ({
      id: m.id,
      label: t(m.label),
      icon: m.id,
      shortcut: i < 9 ? `Ctrl+${i + 1}` : undefined,
      run: () => setActive(m.id),
    }));
    list.push({
      id: "theme",
      label: t("palette.theme"),
      icon: "theme",
      run: () => void update("theme", document.documentElement.dataset.theme === "dark" ? "light" : "dark"),
    });
    list.push({ id: "sync-now", label: t("sync.now"), icon: "sync", shortcut: "Ctrl+Shift+S", run: () => void syncNow() });
    list.push({ id: "shortcuts", label: t("keys.title"), icon: "diagnostics", shortcut: "F1", run: () => setHelp(true) });
    return list;
  }, [t, update, syncNow, MODULES]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === "F1") {
        e.preventDefault();
        setHelp(true);
        return;
      }
      if (!e.ctrlKey || e.altKey) return;
      if (e.shiftKey && e.key.toLowerCase() === "s") {
        e.preventDefault();
        void syncNow();
      } else if (e.key.toLowerCase() === "k") {
        e.preventDefault();
        setPalette(true);
      } else if (e.key === ",") {
        e.preventDefault();
        setActive("settings");
      } else if (/^[1-9]$/.test(e.key)) {
        const target = MODULES[Number(e.key) - 1];
        if (target) {
          e.preventDefault();
          setActive(target.id);
        }
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [syncNow, MODULES]);

  if (!settings) {
    return <div className="content" />;
  }

  // A screen that left the menu (the cloud closed on the Goblin Manager): back to the first one.
  const current = MODULES.find((m) => m.id === active) ?? MODULES[0];
  const groups: Array<{ id: "economy" | "market" | "app"; label: string }> = [
    { id: "economy", label: t("nav.group.economy") },
    { id: "market", label: t("nav.group.market") },
    { id: "app", label: t("nav.group.app") },
  ];

  const pill: { css: string; text: TextKey } = !sync?.watching
    ? { css: "off", text: "top.sync.off" }
    : sync.last?.status === "error"
      ? { css: "warn", text: "top.sync.error" }
      : { css: "ok", text: "top.sync.on" };

  let page: JSX.Element;
  if (current.id === "dashboard") page = <Dashboard onNavigate={navigate} />;
  else if (current.id === "goblin") page = <GoblinManager />;
  else if (current.id === "transactions") page = <Transactions key={txFilter.n} initial={txFilter.filter} />;
  else if (current.id === "reports") page = <Reports onNavigate={navigate} />;
  else if (current.id === "inventory") page = <Inventory />;
  else if (current.id === "professions") page = <Professions />;
  else if (current.id === "disenchant") page = <Disenchant />;
  else if (current.id === "search") page = <Search key={searchFocus.n} focus={searchFocus.itemId} />;
  else if (current.id === "lists") page = <Lists />;
  else if (current.id === "auctions") page = <Auctions />;
  else if (current.id === "alerts") page = <Alerts />;
  else if (current.id === "settings") page = <SettingsPage jump={settingsJump} onJumped={settingsJumped} />;
  else if (current.id === "diagnostics") page = <Diagnostics />;
  else if (current.id === "admin") page = <AdminPage />;
  else if (current.id === "updates") page = <Updates onReloadThen={(next) => setAfterReload(() => next)} />;
  else page = <Placeholder module={current} />;

  return (
    <div className="shell">
      <a className="skip-link" href="#main">{t("keys.skip")}</a>
      <div className="brand" role="region" aria-label="Auction Detonator">
        <div className="brand-mark" aria-hidden="true"><TorpedoMark size={20} /></div>
        <div>
          <Wordmark />
          <small>Companion</small>
        </div>
      </div>
      <nav className="sidebar" aria-label="Menu">
        {groups.map((group) => (
          <div key={group.id} style={group.id === "app" ? { marginTop: "auto" } : undefined}>
            <div className="nav-group">{group.label}</div>
            {MODULES.filter((m) => m.group === group.id).map((m) => (
              <button key={m.id} className="nav-item" data-module={m.id} aria-current={m.id === active ? "page" : undefined}
                onClick={() => navigate(m.id, m.id === "transactions" ? {} : undefined)}>
                <Icon name={m.id} />
                {t(m.label)}
                {m.phase > CURRENT_PHASE && <span className="phase-tag">F{m.phase}</span>}
                {m.id === "alerts" && unread > 0 && (
                  <span className="count-badge" aria-label={t("al.unread", { count: unread })}>{unread > 99 ? "99+" : unread}</span>
                )}
                {m.id === "updates" && updatesWaiting > 0 && (
                  <span className="count-badge" aria-label={t("up.waiting", { count: updatesWaiting })}>{updatesWaiting}</span>
                )}
              </button>
            ))}
          </div>
        ))}
      </nav>
      <header className="topbar">
        <button className="search-button" onClick={() => setPalette(true)}>
          <Icon name="search" size={16} />
          {t("top.search")}
        </button>
        <ServerPicker onChange={() => setScopeN((n) => n + 1)} />
        <LanguagePicker />
        <div className="topbar-spacer" />
        {license?.status === "local" && (
          <button className="pill off" title={t("mode.pill.tip")} aria-label={t("mode.pill.tip")} onClick={() => {
            setSettingsJump({ tab: "sync", anchor: "datamode" });
            setActive("settings");
          }}>
            <span className="dot" />
            {t("mode.pill")}
          </button>
        )}
        {/* The phone app reads the cloud copy: its downloads only with the cloud open (PhoneApp.tsx). */}
        {license?.cloud && (
          <button className="pill phone-pill" title={t("top.phone")} aria-label={t("top.phone")} aria-haspopup="dialog"
            onClick={() => setPhoneApp(true)}>
            <Icon name="phone" size={14} />
            <span className="phone-text">{t("top.phone")}</span>
          </button>
        )}
        {license && license.status !== "dev" && (
          <button className="pill support-pill" title={t("top.support")} aria-label={t("top.support")} aria-haspopup="dialog"
            onClick={() => setDonate(true)}>
            <Icon name="heart" size={14} />
            <span className="support-text">{t("top.support")}</span>
          </button>
        )}
        <button className={`pill ${pill.css}`} title={t("dash.sync.text")} onClick={() => {
          setSettingsJump({ tab: "sync", anchor: "sync" });
          setActive("settings");
        }}>
          <span className="dot" />
          {t(pill.text)}
        </button>
      </header>
      <main className="content" id="main" tabIndex={-1} aria-live="polite">
        <ErrorBoundary key={scopeN} language={settings.language} screen={current.id} onHome={() => setActive("dashboard")}>
          {page}
        </ErrorBoundary>
      </main>
      {palette && <Palette commands={commands} onClose={() => setPalette(false)} />}
      {help && <Shortcuts onClose={() => setHelp(false)} />}
      {donate && <DonateDialog onClose={() => setDonate(false)} />}
      {phoneApp && <PhoneAppDialog onClose={() => setPhoneApp(false)} />}
      {reloadAsk && (
        <ReloadAsk folders={reloadAsk} onClose={() => {
          setReloadAsk(null);
          if (afterReload) {
            const next = afterReload;
            setAfterReload(null);
            next();
          }
        }} />
      )}
    </div>
  );
}
