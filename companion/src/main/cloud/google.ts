/**
 * "Sign in with Google" for a desktop app, the way Google recommends (RFC 8252):
 * the app opens the system browser on Google's page, Google sends the answer back to a one-time
 * local address (http://127.0.0.1:<random port>), and PKCE makes a stolen code useless.
 * The app never sees the Google password. The result is a Google ID token, which Firebase turns
 * into a Firebase account (CloudAuth.signInWithGoogle).
 */
import { createHash, randomBytes } from "node:crypto";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { CloudError, type FetchFn } from "./client";

export const GOOGLE_AUTH_URL = "https://accounts.google.com/o/oauth2/v2/auth";
export const GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token";

export interface GoogleSignInOptions {
  clientId: string;
  clientSecret: string;
  /** Opens the URL in the user's browser (shell.openExternal in the app). */
  openBrowser(url: string): void | Promise<void>;
  fetchFn?: FetchFn;
  timeoutMs?: number;
}

function base64url(data: Buffer): string {
  return data.toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const PAGE = `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>Auction Detonator Companion</title>
<style>body{font-family:system-ui,sans-serif;background:#15161a;color:#e8e6e1;display:grid;place-items:center;height:100vh;margin:0}
main{max-width:420px;text-align:center}h1{color:#e0b44c;font-size:20px}</style></head>
<body><main><h1>Auction Detonator Companion</h1><p>{text}</p></main></body></html>`;

/** Runs the whole browser sign-in. Returns the Google ID token. */
export async function googleSignIn(options: GoogleSignInOptions): Promise<string> {
  const fetchFn = options.fetchFn ?? fetch;
  const verifier = base64url(randomBytes(32));
  const challenge = base64url(createHash("sha256").update(verifier).digest());
  const state = base64url(randomBytes(16));

  let server: Server | null = null;
  const answer = new Promise<{ code: string; redirectUri: string }>((resolve, reject) => {
    let redirectUri = "";
    const timer = setTimeout(() => reject(new CloudError("google: no answer from the browser (time is up)", null, true)),
      options.timeoutMs ?? 5 * 60_000);
    server = createServer((req, res) => {
      // Any program on the PC can call this address: a bad request line must never throw.
      let url: URL;
      try {
        url = new URL(req.url ?? "/", "http://127.0.0.1");
      } catch {
        res.writeHead(400).end();
        return;
      }
      if (req.method !== "GET") {
        res.writeHead(405, { Allow: "GET" }).end();
        return;
      }
      if (url.pathname !== "/") {
        res.writeHead(404).end();
        return;
      }
      const reply = (ok: boolean): void => {
        const text = ok
          ? "Pronto! Pode fechar esta aba e voltar ao app. / Done! You can close this tab."
          : "O login não terminou. Volte ao app e tente de novo. / Sign-in did not finish. Go back to the app and try again.";
        res.writeHead(ok ? 200 : 400, { "Content-Type": "text/html; charset=utf-8" }).end(PAGE.replace("{text}", text));
      };
      const code = url.searchParams.get("code");
      // Without our state the call did not come from Google's page for this sign-in (any program on
      // the PC can call this address): answer 400 and keep waiting for the real one.
      if (url.searchParams.get("state") !== state) {
        reply(false);
        return;
      }
      if (!code) {
        reply(false);
        clearTimeout(timer);
        reject(new CloudError(`google: ${url.searchParams.get("error") ?? "bad answer"}`, null, true));
        return;
      }
      reply(true);
      clearTimeout(timer);
      resolve({ code, redirectUri });
    });
    server.listen(0, "127.0.0.1", () => {
      redirectUri = `http://127.0.0.1:${(server?.address() as AddressInfo).port}`;
      const params = new URLSearchParams({
        client_id: options.clientId,
        redirect_uri: redirectUri,
        response_type: "code",
        scope: "openid email profile",
        code_challenge: challenge,
        code_challenge_method: "S256",
        state,
        prompt: "select_account",
      });
      Promise.resolve(options.openBrowser(`${GOOGLE_AUTH_URL}?${params.toString()}`)).catch(reject);
    });
    server.on("error", reject);
  });

  try {
    const { code, redirectUri } = await answer;
    let response: Response;
    try {
      response = await fetchFn(GOOGLE_TOKEN_URL, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({
          code,
          client_id: options.clientId,
          client_secret: options.clientSecret,
          redirect_uri: redirectUri,
          grant_type: "authorization_code",
          code_verifier: verifier,
        }).toString(),
        signal: AbortSignal.timeout(60_000),
      });
    } catch (error) {
      throw new CloudError(`google: ${(error as Error).message}`, null, false);
    }
    if (!response.ok) throw new CloudError(`google: HTTP ${response.status}`, response.status, true);
    const body = (await response.json()) as { id_token?: string };
    if (!body.id_token) throw new CloudError("google: no id token", null, true);
    return body.id_token;
  } finally {
    (server as Server | null)?.close();
  }
}
