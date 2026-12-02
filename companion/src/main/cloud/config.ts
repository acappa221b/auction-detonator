/**
 * The Firebase project of the community base (project "auctionatorpedo").
 *
 * The project id, bucket and database are public names. The Web apiKey is public too (it names
 * the project; security comes from the rules in backend/). The Google sign-in client of a
 * desktop app has a "secret" that Google itself says is not confidential. Still, the keys stay
 * out of the public repository: the build reads them from companion/.env.local (see
 * .env.example) and puts them inside the app. No admin key or service account is ever here.
 *
 * Without an apiKey the cloud is off and the app works fully offline. Tests and the local
 * emulators use the APEDO_* environment variables, which win only when `allowEnv` is true: the
 * caller passes !app.isPackaged, so the installed app never reads them (another program could
 * otherwise point it to a server of its own).
 */
export interface CloudConfig {
  apiKey: string;
  projectId: string;
  storageBucket: string;
  /** The Firestore database ("(default)" or a named one). */
  databaseId: string;
  /** Google sign-in (OAuth client of type "Desktop app"). Empty = only the anonymous account. */
  google?: { clientId: string; clientSecret: string };
  /** Local Firebase emulators (tests only), e.g. { auth: "http://127.0.0.1:9099", ... }. */
  emulator?: { auth: string; firestore: string; storage: string; functions?: string };
  /** An e-mail address for help, or "" (only the form inside the app). */
  supportEmail?: string;
}

declare const __APEDO_BUILD_CLOUD__: { apiKey: string; googleClientId: string; googleClientSecret: string; supportEmail?: string } | undefined;

const BUILD = typeof __APEDO_BUILD_CLOUD__ !== "undefined"
  ? __APEDO_BUILD_CLOUD__
  : { apiKey: "", googleClientId: "", googleClientSecret: "", supportEmail: "" };

export const FIREBASE_PROJECT = {
  projectId: "auctionatorpedo",
  storageBucket: "auctionatorpedo.firebasestorage.app",
  databaseId: "auctiona-torpedo-db",
};

export function cloudConfig(source: NodeJS.ProcessEnv = process.env, allowEnv = false): CloudConfig {
  const env: NodeJS.ProcessEnv = allowEnv ? source : {};
  const config: CloudConfig = {
    apiKey: env.APEDO_FIREBASE_API_KEY ?? BUILD.apiKey,
    projectId: env.APEDO_FIREBASE_PROJECT_ID ?? FIREBASE_PROJECT.projectId,
    storageBucket: env.APEDO_FIREBASE_STORAGE_BUCKET ?? FIREBASE_PROJECT.storageBucket,
    databaseId: env.APEDO_FIRESTORE_DATABASE ?? FIREBASE_PROJECT.databaseId,
    supportEmail: env.APEDO_SUPPORT_EMAIL ?? BUILD.supportEmail ?? "",
  };
  const clientId = env.APEDO_GOOGLE_CLIENT_ID ?? BUILD.googleClientId;
  const clientSecret = env.APEDO_GOOGLE_CLIENT_SECRET ?? BUILD.googleClientSecret;
  if (clientId && clientSecret) config.google = { clientId, clientSecret };
  if (env.APEDO_FIREBASE_EMULATOR) {
    const host = env.APEDO_FIREBASE_EMULATOR.replace(/\/$/, "");
    config.emulator = {
      auth: `${host}:${env.APEDO_FIREBASE_AUTH_PORT ?? "9099"}`,
      firestore: `${host}:${env.APEDO_FIREBASE_FIRESTORE_PORT ?? "8080"}`,
      storage: `${host}:${env.APEDO_FIREBASE_STORAGE_PORT ?? "9199"}`,
      functions: `${host}:${env.APEDO_FIREBASE_FUNCTIONS_PORT ?? "5001"}`,
    };
  }
  return config;
}

export function isCloudConfigured(config: CloudConfig): boolean {
  return Boolean(config.apiKey && config.projectId && config.storageBucket && config.databaseId);
}
