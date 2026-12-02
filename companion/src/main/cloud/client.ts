/**
 * Talks to Firebase over its public REST APIs, from the main process only (the window has no
 * network). Sign-in is anonymous: no e-mail, no password, no name. The refresh token is kept
 * encrypted by Windows (Electron safeStorage) through the TokenStore given by the caller.
 */
import { cdnUrl, UPDATES_CDN } from "../cdn";
import { readCapped, TooBigError } from "../net";
import type { CloudConfig } from "./config";

export type FetchFn = typeof fetch;

export class CloudError extends Error {
  constructor(
    message: string,
    readonly status: number | null,
    /** True when sending the same thing again cannot work (a bad file, refused by the rules). */
    readonly permanent: boolean,
  ) {
    super(message);
    this.name = "CloudError";
  }
}

export interface TokenStore {
  load(): string | null;
  save(refreshToken: string | null): void;
}

export class MemoryTokenStore implements TokenStore {
  constructor(private value: string | null = null) {}
  load(): string | null {
    return this.value;
  }
  save(refreshToken: string | null): void {
    this.value = refreshToken;
  }
}

function urls(config: CloudConfig) {
  const e = config.emulator;
  return {
    signUp: `${e ? `${e.auth}/` : "https://"}identitytoolkit.googleapis.com/v1/accounts:signUp?key=${config.apiKey}`,
    signInWithIdp: `${e ? `${e.auth}/` : "https://"}identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=${config.apiKey}`,
    refresh: `${e ? `${e.auth}/` : "https://"}securetoken.googleapis.com/v1/token?key=${config.apiKey}`,
    storage: `${e ? e.storage : "https://firebasestorage.googleapis.com"}/v0/b/${config.storageBucket}/o`,
    firestore: `${e ? e.firestore : "https://firestore.googleapis.com"}/v1/projects/${config.projectId}/databases/${encodeURIComponent(config.databaseId)}/documents`,
    /** A callable Cloud Function (region us-central1). */
    fn: (name: string) => e?.functions
      ? `${e.functions}/${config.projectId}/us-central1/${name}`
      : `https://us-central1-${config.projectId}.cloudfunctions.net/${name}`,
  };
}

async function failure(response: Response, what: string): Promise<CloudError> {
  let detail = "";
  try {
    detail = (await response.text()).slice(0, 200);
  } catch {
    // no body
  }
  const permanent = response.status === 400 || response.status === 413;
  return new CloudError(`${what}: HTTP ${response.status} ${detail}`.trim(), response.status, permanent);
}

async function call(fetchFn: FetchFn, url: string, init: RequestInit, what: string): Promise<Response> {
  try {
    return await fetchFn(url, { ...init, signal: AbortSignal.timeout(60_000) });
  } catch (error) {
    throw new CloudError(`${what}: ${(error as Error).message}`, null, false);
  }
}

/** Who is signed in on this PC. Kept (encrypted) by the TokenStore. */
export interface Session {
  refreshToken: string;
  provider: "anonymous" | "google";
  email?: string;
  name?: string;
}

export interface AuthStatus {
  signedIn: boolean;
  uid: string | null;
  provider: Session["provider"] | null;
  email: string | null;
  name: string | null;
}

function readSession(text: string | null): Session | null {
  if (!text) return null;
  try {
    const value = JSON.parse(text) as Partial<Session>;
    if (value && typeof value.refreshToken === "string" && (value.provider === "anonymous" || value.provider === "google")) {
      return value as Session;
    }
  } catch {
    // A plain token from version 0.2.0: an anonymous account.
  }
  return { refreshToken: text, provider: "anonymous" };
}

interface IdpAnswer {
  idToken: string;
  refreshToken: string;
  localId: string;
  expiresIn: string;
  email?: string;
  displayName?: string;
}

export class CloudAuth {
  private idToken: string | null = null;
  private uid: string | null = null;
  private expiresAt = 0;

  constructor(
    private readonly config: CloudConfig,
    private readonly store: TokenStore,
    private readonly fetchFn: FetchFn = fetch,
    private readonly now: () => number = Date.now,
    /** False in the app (Google sign-in is required): no anonymous account is ever made. */
    private readonly anonymous = true,
  ) {}

  private session(): Session | null {
    return readSession(this.store.load());
  }

  status(): AuthStatus {
    const session = this.session();
    return {
      signedIn: session !== null,
      uid: this.uid,
      provider: session?.provider ?? null,
      email: session?.email ?? null,
      name: session?.name ?? null,
    };
  }

  signOut(): void {
    this.store.save(null);
    this.idToken = null;
    this.uid = null;
    this.expiresAt = 0;
  }

  /** A valid id token: signs in (anonymous) the first time, refreshes when it is old. */
  async token(): Promise<{ idToken: string; uid: string }> {
    if (this.idToken && this.uid && this.now() < this.expiresAt - 60_000) {
      return { idToken: this.idToken, uid: this.uid };
    }
    const u = urls(this.config);
    const session = this.session();
    if (session) {
      const response = await call(this.fetchFn, u.refresh, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: session.refreshToken }).toString(),
      }, "refresh");
      if (response.ok) {
        const body = (await response.json()) as { id_token: string; refresh_token: string; user_id: string; expires_in: string };
        return this.keep({ ...session, refreshToken: body.refresh_token }, body.id_token, body.user_id, Number(body.expires_in));
      }
      if (response.status !== 400) throw await failure(response, "refresh");
      this.store.save(null); // the account is gone: start a new anonymous one
    }
    if (!this.anonymous) throw new CloudError("sign in with Google first", null, false);
    const response = await call(this.fetchFn, u.signUp, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ returnSecureToken: true }),
    }, "sign in");
    if (!response.ok) throw await failure(response, "sign in");
    const body = (await response.json()) as { idToken: string; refreshToken: string; localId: string; expiresIn: string };
    return this.keep({ refreshToken: body.refreshToken, provider: "anonymous" }, body.idToken, body.localId, Number(body.expiresIn));
  }

  /**
   * Signs in with a Google ID token. An anonymous account on this PC becomes the Google account
   * (same id: nothing is lost). When that Google account already exists, it signs into it.
   */
  async signInWithGoogle(googleIdToken: string): Promise<AuthStatus> {
    const u = urls(this.config);
    const send = async (link: string | null): Promise<Response> => call(this.fetchFn, u.signInWithIdp, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        postBody: `id_token=${encodeURIComponent(googleIdToken)}&providerId=google.com`,
        requestUri: "http://localhost",
        returnSecureToken: true,
        returnIdpCredential: true,
        ...(link ? { idToken: link } : {}),
      }),
    }, "google sign in");
    let link: string | null = null;
    if (this.session()?.provider === "anonymous") {
      try {
        link = (await this.token()).idToken;
      } catch {
        link = null;
      }
    }
    let response = await send(link);
    if (!response.ok && link) {
      const text = await response.clone().text();
      if (/FEDERATED_USER_ID_ALREADY_LINKED|CREDENTIAL_TOO_OLD|EMAIL_EXISTS/.test(text)) response = await send(null);
    }
    if (!response.ok) throw await failure(response, "google sign in");
    const body = (await response.json()) as IdpAnswer;
    this.keep({ refreshToken: body.refreshToken, provider: "google", email: body.email, name: body.displayName },
      body.idToken, body.localId, Number(body.expiresIn));
    return this.status();
  }

  /** The next call signs in again (after the server refused the token). */
  forget(): void {
    this.idToken = null;
    this.expiresAt = 0;
  }

  private keep(session: Session, idToken: string, uid: string, expiresIn: number): { idToken: string; uid: string } {
    if (!idToken || !uid || !session.refreshToken) throw new CloudError("sign in: empty answer", null, false);
    this.store.save(JSON.stringify(session));
    this.idToken = idToken;
    this.uid = uid;
    this.expiresAt = this.now() + (Number.isFinite(expiresIn) ? expiresIn : 3600) * 1000;
    return { idToken, uid };
  }
}

export interface MarketInfo {
  version: number;
  generatedAt: number;
  items: number;
}

export class CloudClient {
  constructor(
    private readonly config: CloudConfig,
    readonly auth: CloudAuth,
    private readonly fetchFn: FetchFn = fetch,
  ) {}

  /** Sends one file to Storage. The same name again replaces it (an upload is idempotent). */
  async upload(path: string, body: Uint8Array): Promise<void> {
    const response = await this.authorized((token) => call(this.fetchFn,
      `${urls(this.config).storage}?uploadType=media&name=${encodeURIComponent(path)}`,
      { method: "POST", headers: { Authorization: `Firebase ${token}`, "Content-Type": "application/gzip" }, body },
      "upload"));
    if (!response.ok) throw await failure(response, "upload");
  }

  /** Downloads one file, or null when it does not exist. */
  async download(path: string, maxBytes: number): Promise<Uint8Array | null> {
    const response = await this.authorized((token) => call(this.fetchFn,
      `${urls(this.config).storage}/${encodeURIComponent(path)}?alt=media`,
      { headers: { Authorization: `Firebase ${token}` } }, "download"));
    if (response.status === 404) return null;
    if (!response.ok) throw await failure(response, "download");
    try {
      return await readCapped(response, maxBytes);
    } catch (e) {
      if (e instanceof TooBigError) throw new CloudError("download: file too big", null, true);
      throw e;
    }
  }

  /**
   * A file of houses/ (the auction house prices, the same for every player): from the Cloudflare
   * copy first, where downloads cost nothing (11/11/2026), with the account's token (the Worker
   * checks it as storage.rules do, backend/cloudflare-updates/src/index.js). Anything but a 200, or
   * a 404 the Worker got from Firebase, and Firebase answers as before: an old Worker, a Cloudflare
   * outage or a refused token never stop the prices.
   */
  async downloadShared(path: string, maxBytes: number, base: string = UPDATES_CDN): Promise<Uint8Array | null> {
    const url = !this.config.emulator && path.startsWith("houses/") ? cdnUrl(path, base) : null;
    if (url) {
      try {
        const { idToken } = await this.auth.token();
        const response = await call(this.fetchFn, url, { headers: { Authorization: `Firebase ${idToken}` } }, "download");
        if (response.ok) return await readCapped(response, maxBytes);
        if (response.status === 404 && response.headers.get("x-adeto-source") === "firebase") return null;
      } catch (e) {
        if (e instanceof TooBigError) throw new CloudError("download: file too big", null, true);
        // Cloudflare did not answer: Firebase does.
      }
    }
    return this.download(path, maxBytes);
  }

  /** The version of a market's community snapshot (Firestore markets/<file id>), or null. */
  async marketInfo(docId: string): Promise<MarketInfo | null> {
    const response = await this.authorized((token) => call(this.fetchFn,
      `${urls(this.config).firestore}/markets/${encodeURIComponent(docId)}`,
      { headers: { Authorization: `Bearer ${token}` } }, "market"));
    if (response.status === 404) return null;
    if (!response.ok) throw await failure(response, "market");
    const body = (await response.json()) as { fields?: Record<string, { integerValue?: string; doubleValue?: number }> };
    const field = (name: string): number => {
      const value = body.fields?.[name];
      return Number(value?.integerValue ?? value?.doubleValue ?? NaN);
    };
    const info = { version: field("version"), generatedAt: field("generatedAt"), items: field("items") };
    return Number.isFinite(info.version) && Number.isFinite(info.generatedAt) ? info : null;
  }

  /** Calls a callable Cloud Function ({ data } in, { result } out) with the account's token. */
  async callFunction<T>(name: string, data: unknown): Promise<T> {
    const response = await this.authorized((token) => call(this.fetchFn, urls(this.config).fn(name), {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: JSON.stringify({ data }),
    }, name));
    if (!response.ok) throw await failure(response, name);
    const body = (await response.json()) as { result?: T };
    if (body.result === undefined) throw new CloudError(`${name}: empty answer`, null, false);
    return body.result;
  }

  /** One call with a token; a 401 signs in again once. */
  private async authorized(send: (token: string) => Promise<Response>): Promise<Response> {
    let { idToken } = await this.auth.token();
    let response = await send(idToken);
    if (response.status === 401) {
      this.auth.forget();
      ({ idToken } = await this.auth.token());
      response = await send(idToken);
    }
    return response;
  }
}
