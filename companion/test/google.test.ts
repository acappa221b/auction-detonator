import { connect } from "node:net";
import { describe, expect, it } from "vitest";
import { CloudAuth, MemoryTokenStore, type FetchFn } from "../src/main/cloud/client";
import type { CloudConfig } from "../src/main/cloud/config";
import { cloudConfig, isCloudConfigured } from "../src/main/cloud/config";
import { GOOGLE_AUTH_URL, GOOGLE_TOKEN_URL, googleSignIn } from "../src/main/cloud/google";

const CONFIG: CloudConfig = { apiKey: "k", projectId: "p", storageBucket: "b", databaseId: "(default)" };

describe("Google sign-in in the browser (PKCE, local address)", () => {
  it("opens Google's page, takes the answer, and trades the code for an ID token", async () => {
    let opened = "";
    let tokenBody = "";
    const fetchFn = (async (url: string | URL | Request, init?: RequestInit) => {
      expect(String(url)).toBe(GOOGLE_TOKEN_URL);
      tokenBody = String(init?.body);
      return Response.json({ id_token: "google-id-token" });
    }) as FetchFn;
    const result = googleSignIn({
      clientId: "client-1",
      clientSecret: "secret-1",
      fetchFn,
      openBrowser: async (url) => {
        opened = url;
        const params = new URL(url).searchParams;
        // What the browser does after the user picks an account:
        const back = await fetch(`${params.get("redirect_uri")}/?code=code-1&state=${params.get("state")}`);
        expect(back.status).toBe(200);
      },
    });
    expect(await result).toBe("google-id-token");
    const params = new URL(opened).searchParams;
    expect(opened.startsWith(`${GOOGLE_AUTH_URL}?`)).toBe(true);
    expect(params.get("redirect_uri")).toMatch(/^http:\/\/127\.0\.0\.1:\d+$/);
    expect(params.get("code_challenge_method")).toBe("S256");
    expect(params.get("scope")).toBe("openid email profile");
    const sent = new URLSearchParams(tokenBody);
    expect(sent.get("code")).toBe("code-1");
    expect(sent.get("code_verifier")?.length).toBeGreaterThanOrEqual(43);
    expect(sent.get("client_secret")).toBe("secret-1");
  });

  /** Sends a raw request line (fetch cannot send "GET //") and returns the HTTP status. */
  const rawStatus = (base: string, request: string): Promise<number> => new Promise((resolve, reject) => {
    const { hostname, port } = new URL(base);
    const socket = connect(Number(port), hostname, () => socket.write(request));
    let text = "";
    socket.on("data", (chunk) => { text += String(chunk); });
    socket.on("end", () => resolve(Number(/^HTTP\/1\.1 (\d{3})/.exec(text)?.[1] ?? 0)));
    socket.on("error", reject);
  });

  it("ignores an answer with a wrong or missing state, and other methods, then takes the real one", async () => {
    const statuses: number[] = [];
    let tokenBody = "";
    let browser: Promise<void> = Promise.resolve();
    const result = googleSignIn({
      clientId: "c", clientSecret: "s",
      fetchFn: (async (_url: string | URL | Request, init?: RequestInit) => {
        tokenBody = String(init?.body);
        return Response.json({ id_token: "real" });
      }) as FetchFn,
      openBrowser: (url) => {
        browser = (async () => {
          const params = new URL(url).searchParams;
          const redirect = params.get("redirect_uri");
          // Another program on the PC cannot cancel the sign-in or slip its own code in.
          statuses.push((await fetch(`${redirect}/?code=evil&state=forged`)).status);
          statuses.push((await fetch(`${redirect}/?error=access_denied`)).status);
          statuses.push((await fetch(`${redirect}/?code=evil&state=${params.get("state")}`, { method: "POST" })).status);
          // A bad request line ("GET //") is answered 400 and never throws out of the listener.
          statuses.push(await rawStatus(redirect ?? "", "GET // HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"));
          statuses.push((await fetch(`${redirect}/?code=code-1&state=${params.get("state")}`)).status);
        })();
      },
    });
    expect(await result).toBe("real");
    await browser;
    expect(statuses).toEqual([400, 400, 405, 400, 200]);
    expect(new URLSearchParams(tokenBody).get("code")).toBe("code-1");
  });

  it("stops when Google itself says the user said no (right state, no code)", async () => {
    const result = googleSignIn({
      clientId: "c", clientSecret: "s",
      fetchFn: (async () => Response.json({ id_token: "x" })) as FetchFn,
      openBrowser: async (url) => {
        const params = new URL(url).searchParams;
        await fetch(`${params.get("redirect_uri")}/?error=access_denied&state=${params.get("state")}`);
      },
    });
    await expect(result).rejects.toThrow(/access_denied/);
  });

  it("gives up when the browser never answers", async () => {
    await expect(googleSignIn({ clientId: "c", clientSecret: "s", openBrowser: () => undefined, timeoutMs: 50 }))
      .rejects.toThrow(/time is up/);
  });
});

describe("Firebase accounts", () => {
  function firebase(linked: boolean) {
    const calls: Array<{ url: string; body: Record<string, unknown> }> = [];
    const fetchFn = (async (url: string | URL | Request, init?: RequestInit) => {
      const body = init?.body ? (String(url).includes("securetoken") ? {} : JSON.parse(String(init.body))) : {};
      calls.push({ url: String(url), body });
      if (String(url).includes("accounts:signUp")) {
        return Response.json({ idToken: "anon-id", refreshToken: "anon-refresh", localId: "uid-anon", expiresIn: "3600" });
      }
      if (String(url).includes("signInWithIdp")) {
        if (body.idToken && linked) return Response.json({ error: { message: "FEDERATED_USER_ID_ALREADY_LINKED" } }, { status: 400 });
        return Response.json({
          idToken: "g-id", refreshToken: "g-refresh", localId: body.idToken ? "uid-anon" : "uid-google",
          expiresIn: "3600", email: "player@gmail.com", displayName: "Player",
        });
      }
      return new Response("", { status: 500 });
    }) as FetchFn;
    return { calls, fetchFn };
  }

  it("the anonymous account of this PC becomes the Google account (same id)", async () => {
    const { calls, fetchFn } = firebase(false);
    const tokens = new MemoryTokenStore();
    const auth = new CloudAuth(CONFIG, tokens, fetchFn);
    expect((await auth.token()).uid).toBe("uid-anon");
    expect(auth.status()).toMatchObject({ signedIn: true, provider: "anonymous", email: null });
    const status = await auth.signInWithGoogle("google-id-token");
    expect(status).toMatchObject({ signedIn: true, provider: "google", email: "player@gmail.com", uid: "uid-anon" });
    const idp = calls.find((c) => c.url.includes("signInWithIdp"));
    expect(idp?.body).toMatchObject({ idToken: "anon-id", postBody: "id_token=google-id-token&providerId=google.com" });
    // The session survives a restart of the app.
    expect(new CloudAuth(CONFIG, tokens, fetchFn).status()).toMatchObject({ provider: "google", email: "player@gmail.com" });
  });

  it("a Google account used before on another PC: it signs into that account", async () => {
    const { fetchFn } = firebase(true);
    const auth = new CloudAuth(CONFIG, new MemoryTokenStore(), fetchFn);
    await auth.token();
    expect(await auth.signInWithGoogle("google-id-token")).toMatchObject({ provider: "google", uid: "uid-google" });
  });

  it("reads a token saved by version 0.2.0 (a plain string) as an anonymous account", () => {
    const auth = new CloudAuth(CONFIG, new MemoryTokenStore("old-plain-refresh-token"));
    expect(auth.status()).toMatchObject({ signedIn: true, provider: "anonymous" });
  });
});

describe("cloud config", () => {
  it("the project names are built in; the keys come from the build or the environment", () => {
    const config = cloudConfig({});
    expect(config).toMatchObject({ projectId: "auctionatorpedo", storageBucket: "auctionatorpedo.firebasestorage.app", databaseId: "auctiona-torpedo-db" });
    expect(isCloudConfigured(config)).toBe(false); // the tests have no build keys
    const env = { APEDO_FIREBASE_API_KEY: "a", APEDO_GOOGLE_CLIENT_ID: "id", APEDO_GOOGLE_CLIENT_SECRET: "s",
      APEDO_FIREBASE_EMULATOR: "http://127.0.0.1", APEDO_SUPPORT_EMAIL: "x@y.z", APEDO_FIREBASE_PROJECT_ID: "other" };
    const withKeys = cloudConfig(env, true);
    expect(isCloudConfigured(withKeys)).toBe(true);
    expect(withKeys.google).toEqual({ clientId: "id", clientSecret: "s" });
    expect(withKeys.emulator?.auth).toBe("http://127.0.0.1:9099");
    // The installed app (allowEnv false, the default) never takes these from the environment.
    const packaged = cloudConfig(env);
    expect(packaged).toMatchObject({ projectId: "auctionatorpedo", supportEmail: "" });
    expect(packaged.emulator).toBeUndefined();
    expect(packaged.google).toBeUndefined();
    expect(isCloudConfigured(packaged)).toBe(false);
  });
});
