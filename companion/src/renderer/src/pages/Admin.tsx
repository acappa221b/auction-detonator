import { useCallback, useEffect, useState, type FormEvent, type JSX } from "react";
import type { AdminLookup, AdminOverview, AdminSupport, AdminUser } from "@apedo/shared";
import type { AdminRequest, AdminResult } from "../../../common/api";
import { useApp } from "../context";

/**
 * The team's admin tools inside the app (only the e-mails of ADMIN_EMAILS see this screen; the
 * server checks the Google e-mail of every call again): who uses the app, one account by e-mail,
 * and fixes (release the characters, close a help request). The same tools as the site's #admin. Its words are Portuguese or English: only
 * the team reads them.
 */
const PT = {
  title: "Admin",
  subtitle: "Contas dos usuários, pedidos de ajuda e correções. Só a equipe vê esta tela; o servidor confere o e-mail em cada pedido.",
  refresh: "Atualizar",
  users: "Usuários",
  openSupport: "Pedidos abertos",
  find: "Procurar conta pelo e-mail",
  findButton: "Procurar",
  email: "E-mail",
  recent: "Usuários",
  support: "Pedidos de ajuda abertos",
  accountSupport: "Pedidos de ajuda desta conta",
  none: "Nada aqui.",
  status: "Situação",
  seen: "Visto",
  version: "Versão",
  chars: "Personagens",
  kind: "Tipo",
  message: "Mensagem",
  when: "Quando",
  close: "Fechar pedido",
  account: "Conta",
  filter: "Filtrar por e-mail",
  shown: "{shown} de {total}",
  characters: "{n} personagens presos a este e-mail",
  freeChars: "Soltar os personagens",
  freeCharsConfirm: "Soltar os personagens deste e-mail? Outra conta poderá usá-los.",
  backups: "Cópias na nuvem",
  installs: "Instalações",
  done: "Feito.",
  offline: "Sem resposta do servidor. Confira a internet e tente de novo.",
  signin: "Entre com a sua conta Google no app para usar estas ferramentas.",
  denied: "O servidor recusou: esta conta não é da equipe.",
  invalid: "Dado inválido.",
  loading: "Carregando",
};
const EN: typeof PT = {
  title: "Admin",
  subtitle: "User accounts, help requests and fixes. Only the team sees this screen; the server checks the e-mail on every call.",
  refresh: "Refresh",
  users: "Users",
  openSupport: "Open requests",
  find: "Find an account by e-mail",
  findButton: "Find",
  email: "E-mail",
  recent: "Users",
  support: "Open help requests",
  accountSupport: "Help requests of this account",
  none: "Nothing here.",
  status: "Status",
  seen: "Seen",
  version: "Version",
  chars: "Characters",
  kind: "Kind",
  message: "Message",
  when: "When",
  close: "Close request",
  account: "Account",
  filter: "Filter by e-mail",
  shown: "{shown} of {total}",
  characters: "{n} characters tied to this e-mail",
  freeChars: "Release the characters",
  freeCharsConfirm: "Release this e-mail's characters? Another account can use them.",
  backups: "Cloud backups",
  installs: "Installs",
  done: "Done.",
  offline: "No answer from the server. Check the internet and try again.",
  signin: "Sign in with your Google account in the app to use these tools.",
  denied: "The server refused: this account is not the team's.",
  invalid: "Invalid data.",
  loading: "Loading",
};
type Words = typeof PT;

function failure(w: Words, result: AdminResult): string {
  if (result.ok) return "";
  if (result.reason === "offline") return w.offline;
  if (result.reason === "signin") return w.signin;
  if (result.reason === "forbidden") return w.denied;
  return w.invalid;
}

export function AdminPage(): JSX.Element {
  const { settings } = useApp();
  const language = settings?.language ?? "pt-BR";
  const w = language === "pt-BR" ? PT : EN;
  const [overview, setOverview] = useState<AdminOverview | null>(null);
  const [account, setAccount] = useState<AdminLookup | null>(null);
  const [query, setQuery] = useState("");
  const [filter, setFilter] = useState("");
  const shownUsers = (overview?.recentUsers ?? []).filter((u) => !filter.trim() || (u.email ?? "").includes(filter.trim().toLowerCase()));
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<{ ok: boolean; text: string } | null>(null);
  const date = (ms: number | null): string => (ms ? new Date(ms).toLocaleString(language) : "—");

  const call = useCallback(async (request: AdminRequest): Promise<AdminResult> => {
    const result = await window.apedo.adminCall(request);
    if (!result.ok) setNote({ ok: false, text: failure(w, result) });
    return result;
  }, [w]);

  const loadOverview = useCallback(async (): Promise<void> => {
    const result = await call({ action: "overview" });
    if (result.ok && "overview" in result) setOverview(result.overview);
  }, [call]);

  useEffect(() => {
    setBusy(true);
    void loadOverview().finally(() => setBusy(false));
  }, [loadOverview]);

  const run = async (fn: () => Promise<void>): Promise<void> => {
    setBusy(true);
    setNote(null);
    try {
      await fn();
    } finally {
      setBusy(false);
    }
  };

  const lookup = (target: string): Promise<void> => run(async () => {
    const result = await call({ action: "lookup", email: target });
    if (result.ok && "lookup" in result) {
      setAccount(result.lookup);
      setQuery(result.lookup.email);
    }
  });

  /** A change, then the account and the numbers again. */
  const change = (request: AdminRequest): Promise<void> => run(async () => {
    const result = await call(request);
    if (!result.ok) return;
    setNote({ ok: true, text: w.done });
    if (account) {
      const again = await call({ action: "lookup", email: account.email });
      if (again.ok && "lookup" in again) setAccount(again.lookup);
    }
    await loadOverview();
  });

  const submit = (e: FormEvent): void => {
    e.preventDefault();
    if (query.trim()) void lookup(query.trim());
  };

  const counts: Array<[keyof Words, number]> = overview
    ? [["users", overview.counts.users], ["openSupport", overview.counts.openSupport]]
    : [];

  return (
    <>
      <div className="row wrap" style={{ justifyContent: "space-between", alignItems: "flex-start" }}>
        <div>
          <h1 className="page-title">{w.title}</h1>
          <p className="page-subtitle">{w.subtitle}</p>
        </div>
        <button className="button" disabled={busy} onClick={() => void run(loadOverview)}>{w.refresh}</button>
      </div>
      {note && <p className={note.ok ? "notice" : "error-text"} role="status">{note.text}</p>}

      {overview && (
        <div className="grid kpis">
          {counts.map(([k, n]) => (
            <div key={k} className="card kpi static">
              <h2>{w[k]}</h2>
              <div className="value">{n.toLocaleString(language)}</div>
            </div>
          ))}
        </div>
      )}

      <form className="card section" onSubmit={submit}>
        <div className="field" style={{ marginBottom: 0 }}>
          <label htmlFor="admin-email">{w.find}</label>
          <div className="row">
            <input id="admin-email" className="input" type="email" placeholder={w.email} value={query} onChange={(e) => setQuery(e.target.value)} />
            <button className="button primary" type="submit" disabled={busy || !query.trim()}>{w.findButton}</button>
          </div>
        </div>
      </form>

      {account && (
        <div className="card section">
          <h2>{w.account}: <span className="mono">{account.email}</span></h2>
          <div className="admin-rows">
            <div className="row wrap">
              <b>{w.characters.replace("{n}", String(account.characters))}</b>
              {account.characters > 0 && (
                <button className="button danger" disabled={busy} onClick={() => {
                  if (window.confirm(w.freeCharsConfirm)) void change({ action: "freeCharacters", email: account.email });
                }}>{w.freeChars}</button>
              )}
            </div>
          </div>

          <h3 className="section-title">{w.installs}</h3>
          <Users users={account.users} w={w} date={date} />
          <h3 className="section-title">{w.backups}</h3>
          {account.backups.length === 0 ? <p className="hint">{w.none}</p> : (
            <ul className="plain-list">
              {account.backups.map((b) => (
                <li key={`${b.uid}/${b.name}`}><span className="mono">{b.uid}</span> · {b.name} · {(b.size / 1024).toFixed(0)} KB · {date(b.created)}</li>
              ))}
            </ul>
          )}
          <h3 className="section-title">{w.accountSupport}</h3>
          <Support items={account.support} w={w} date={date} busy={busy} onClose={(id) => void change({ action: "closeSupport", id })} />
        </div>
      )}

      {overview && (
        <>
          <h2 className="section-title">{w.support}</h2>
          <Support items={overview.support} w={w} date={date} busy={busy}
            onOpen={(email) => void lookup(email)} onClose={(id) => void change({ action: "closeSupport", id })} />
          <h2 className="section-title">{w.recent}</h2>
          <div className="row wrap" style={{ marginBottom: 10 }}>
            <input className="input" style={{ maxWidth: 360 }} type="search" aria-label={w.filter} placeholder={w.filter}
              value={filter} onChange={(e) => setFilter(e.target.value)} />
            <span className="hint">{w.shown.replace("{shown}", String(shownUsers.length)).replace("{total}", String(overview.recentUsers.length))}</span>
          </div>
          <Users users={shownUsers} w={w} date={date} onOpen={(email) => void lookup(email)} />
        </>
      )}
    </>
  );
}

function Users({ users, w, date, onOpen }: {
  users: AdminUser[]; w: Words; date(ms: number | null): string; onOpen?(email: string): void;
}): JSX.Element {
  if (users.length === 0) return <p className="hint">{w.none}</p>;
  return (
    <div className="card table-card" tabIndex={0} role="region" aria-label={w.users}>
      <table className="table data">
        <thead><tr><th>{w.email}</th><th>{w.status}</th><th>{w.seen}</th><th>{w.version}</th><th className="num">{w.chars}</th></tr></thead>
        <tbody>
          {users.map((u) => (
            <tr key={u.uid}>
              <td className="cut">{u.email && onOpen ? <button className="link-button" onClick={() => onOpen(u.email!)}>{u.email}</button> : (u.email ?? u.uid)}</td>
              <td>{u.status ?? "—"}</td>
              <td className="nowrap">{date(u.lastSeenAt)}</td>
              <td>{u.appVersion ?? "—"}</td>
              <td className="num">{u.characters ?? "—"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function Support({ items, w, date, busy, onOpen, onClose }: {
  items: AdminSupport[]; w: Words; date(ms: number | null): string; busy: boolean; onOpen?(email: string): void; onClose(id: string): void;
}): JSX.Element {
  if (items.length === 0) return <p className="hint">{w.none}</p>;
  return (
    <div className="card table-card" tabIndex={0} role="region" aria-label={w.support}>
      <table className="table data">
        <thead><tr><th>{w.when}</th><th>{w.email}</th><th>{w.kind}</th><th>{w.message}</th><th>{w.status}</th><th><span className="sr">{w.close}</span></th></tr></thead>
        <tbody>
          {items.map((s) => (
            <tr key={s.id}>
              <td className="nowrap">{date(s.createdAt)}</td>
              <td>
                {s.email && onOpen ? <button className="link-button" onClick={() => onOpen(s.email!)}>{s.email}</button> : (s.email ?? "—")}
                {s.newEmail && <div className="hint">→ {s.newEmail}</div>}
                {s.ownerHint && <div className="hint">{s.ownerHint}</div>}
              </td>
              <td>{s.kind}</td>
              <td className="admin-message">{s.message ?? "—"}</td>
              <td>{s.status}</td>
              <td className="actions">{s.status === "open" && <button className="button" disabled={busy} onClick={() => onClose(s.id)}>{w.close}</button>}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
