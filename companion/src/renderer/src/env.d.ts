import type { CompanionApi } from "../../common/api";

declare global {
  interface Window {
    /** The calls the main process offers (src/preload/index.ts). */
    apedo: CompanionApi;
  }
}

export {};
