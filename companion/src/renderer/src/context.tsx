/** App-wide state: the settings and the sync status (both from the main process), and the text function. */
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type JSX, type ReactNode } from "react";
import type { AddonUpdateStatus, LicenseState, Settings, SyncStatus, UpdateStatus } from "../../common/api";
import { isAdminEmail } from "@apedo/shared";
import { setOsName, translate, type TextKey } from "./i18n";

interface AppState {
  settings: Settings | null;
  update<K extends keyof Settings>(key: K, value: Settings[K]): Promise<void>;
  t(key: TextKey, vars?: Record<string, string | number>): string;
  sync: SyncStatus | null;
  updateStatus: UpdateStatus | null;
  refreshSync(): Promise<void>;
  setSync(status: SyncStatus): void;
  /** Goes up each time new data comes in (a file read, the server picked): screens load again. */
  dataVersion: number;
  bumpData(): void;
  /** May this PC use the app (Google account and license); null until the main process answers. */
  license: LicenseState | null;
  setLicense(state: LicenseState): void;
  /** The addon in each WoW: Forever folder and the newest version. */
  addonStatus: AddonUpdateStatus | null;
  setAddonStatus(status: AddonUpdateStatus): void;
  /** Updates waiting: the addon (a folder needs it) and the app (a newer version found). */
  updatesWaiting: number;
  /** The folders that just got the addon: the "/reload" window shows while this is not null. */
  reloadAsk: string[] | null;
  setReloadAsk(folders: string[] | null): void;
  /** The team (ADMIN_EMAILS) or a development build: Diagnostics shows. */
  admin: boolean;
}

const SYNC_POLL_MS = 10_000;

const AppContext = createContext<AppState | null>(null);

function applyTheme(theme: Settings["theme"]): void {
  document.documentElement.dataset.theme = theme === "light" ? "light" : "dark";
}

export function AppProvider({ children }: { children: ReactNode }): JSX.Element {
  const [settings, setSettings] = useState<Settings | null>(null);
  const [sync, setSync] = useState<SyncStatus | null>(null);
  const [updateStatus, setUpdateStatus] = useState<UpdateStatus | null>(null);
  const [dataVersion, setDataVersion] = useState(0);
  const [license, setLicense] = useState<LicenseState | null>(null);

  useEffect(() => {
    void window.apedo.license().then(setLicense);
    return window.apedo.onLicense(setLicense);
  }, []);
  const bumpData = useCallback(() => setDataVersion((v) => v + 1), []);

  useEffect(() => {
    void window.apedo.updateStatus().then(setUpdateStatus);
    return window.apedo.onUpdateStatus(setUpdateStatus);
  }, []);

  const [addonStatus, setAddonStatus] = useState<AddonUpdateStatus | null>(null);
  const [reloadAsk, setReloadAsk] = useState<string[] | null>(null);
  useEffect(() => {
    void window.apedo.addonUpdateStatus().then(setAddonStatus);
    const stopStatus = window.apedo.onAddonUpdate(setAddonStatus);
    const stopInstalled = window.apedo.onAddonInstalled(setReloadAsk);
    return () => {
      stopStatus();
      stopInstalled();
    };
  }, []);

  useEffect(() => {
    void window.apedo.getSettings().then(setSettings);
  }, []);

  // The system name in the texts ({os}): "Windows" until the main process says it is Linux or macOS.
  const [osName, setOsNameState] = useState(() => setOsName(undefined));
  useEffect(() => {
    void window.apedo.appInfo().then((info) => setOsNameState(setOsName(info.platform))).catch(() => undefined);
  }, []);

  const refreshSync = useCallback(async () => {
    setSync(await window.apedo.syncStatus());
  }, []);

  useEffect(() => {
    void refreshSync();
    const timer = setInterval(() => void refreshSync(), SYNC_POLL_MS);
    return () => clearInterval(timer);
  }, [refreshSync]);

  // A file was read: every screen loads again, right away (not on the next poll).
  useEffect(() => window.apedo.onDataChanged(() => {
    bumpData();
    void refreshSync();
  }), [bumpData, refreshSync]);

  useEffect(() => {
    if (!settings) return;
    applyTheme(settings.theme);
    document.documentElement.lang = settings.language;
  }, [settings]);

  const update = useCallback(async <K extends keyof Settings>(key: K, value: Settings[K]) => {
    setSettings(await window.apedo.setSetting(key, value));
  }, []);

  const t = useCallback(
    (key: TextKey, vars?: Record<string, string | number>) => translate(settings?.language ?? "pt-BR", key, vars),
    // osName: a new t (and a new render) once {os} changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [settings?.language, osName],
  );

  const updatesWaiting = (addonStatus && addonStatus.latest && addonStatus.targets.length > 0 ? 1 : 0)
    + (updateStatus && (updateStatus.state === "downloading" || updateStatus.state === "ready") ? 1 : 0);
  const admin = license?.status === "dev" || isAdminEmail(license?.email);

  const value = useMemo(
    () => ({
      settings, update, t, sync, updateStatus, refreshSync, setSync, dataVersion, bumpData, license, setLicense,
      addonStatus, setAddonStatus, updatesWaiting, reloadAsk, setReloadAsk, admin,
    }),
    [settings, update, t, sync, updateStatus, refreshSync, dataVersion, bumpData, license, addonStatus, updatesWaiting, reloadAsk, admin],
  );
  return <AppContext.Provider value={value}>{children}</AppContext.Provider>;
}

export function useApp(): AppState {
  const state = useContext(AppContext);
  if (!state) throw new Error("useApp outside AppProvider");
  return state;
}
