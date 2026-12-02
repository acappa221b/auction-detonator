import { resolve } from "node:path";
import { defineConfig, externalizeDepsPlugin, loadEnv } from "electron-vite";
import type { Plugin } from "vite";
import react from "@vitejs/plugin-react";
import { metaContentSecurityPolicy } from "./src/main/csp";

// The shared package is TypeScript source: it is bundled, never loaded from node_modules.
const shared = { "@apedo/shared": resolve(__dirname, "../packages/shared/src/index.ts") };

// The built window loads from a file, which gets no HTTP headers: its strict
// Content-Security-Policy goes in the page itself (same text as the main process, src/main/csp.ts).
// The dev page gets it from the main process.
const BUILD_CSP = metaContentSecurityPolicy();

const cspMeta: Plugin = {
  name: "apedo-csp-meta",
  apply: "build",
  transformIndexHtml: () => [{ tag: "meta", attrs: { "http-equiv": "Content-Security-Policy", content: BUILD_CSP }, injectTo: "head-prepend" }],
};

export default defineConfig(({ mode }) => {
  // The cloud keys come from companion/.env.local (ignored by git) or the build's environment,
  // and go into the main process only (the window never sees them).
  const env = { ...loadEnv(mode, __dirname, "APEDO_"), ...process.env };
  const cloud = {
    apiKey: env.APEDO_FIREBASE_API_KEY ?? "",
    googleClientId: env.APEDO_GOOGLE_CLIENT_ID ?? "",
    googleClientSecret: env.APEDO_GOOGLE_CLIENT_SECRET ?? "",
    supportEmail: env.APEDO_SUPPORT_EMAIL ?? "",
  };
  return {
    main: {
      plugins: [externalizeDepsPlugin({ exclude: ["@apedo/shared"] })],
      resolve: { alias: shared },
      define: { __APEDO_BUILD_CLOUD__: JSON.stringify(cloud) },
    },
    preload: {
      plugins: [externalizeDepsPlugin({ exclude: ["@apedo/shared"] })],
      resolve: { alias: shared },
    },
    renderer: {
      plugins: [react(), cspMeta],
      resolve: { alias: shared },
    },
  };
});
