/**
 * The bridge: the window gets window.apedo with the calls of src/common/api.ts, and nothing else
 * (no ipcRenderer, no Node).
 */
import { contextBridge, ipcRenderer } from "electron";
import { IPC, type CompanionApi } from "../common/api";

const api: CompanionApi = {
  getSettings: () => ipcRenderer.invoke(IPC.getSettings),
  setSetting: (key, value) => ipcRenderer.invoke(IPC.setSetting, key, value),
  findSavedVariables: () => ipcRenderer.invoke(IPC.findSavedVariables),
  inspectFile: (path) => ipcRenderer.invoke(IPC.inspectFile, path),
  recentLogs: (limit) => ipcRenderer.invoke(IPC.recentLogs, limit),
  appInfo: () => ipcRenderer.invoke(IPC.appInfo),
  chooseFolder: () => ipcRenderer.invoke(IPC.chooseFolder),
  gameFolders: () => ipcRenderer.invoke(IPC.gameFolders),
  syncStatus: () => ipcRenderer.invoke(IPC.syncStatus),
  syncNow: () => ipcRenderer.invoke(IPC.syncNow),
  cloudSignOut: () => ipcRenderer.invoke(IPC.cloudSignOut),
  cloudGoogleSignIn: () => ipcRenderer.invoke(IPC.cloudGoogleSignIn),
  updateStatus: () => ipcRenderer.invoke(IPC.updateStatus),
  updateCheck: () => ipcRenderer.invoke(IPC.updateCheck),
  updateInstall: () => ipcRenderer.invoke(IPC.updateInstall),
  characters: () => ipcRenderer.invoke(IPC.characters),
  categories: () => ipcRenderer.invoke(IPC.categories),
  financeSummary: (query) => ipcRenderer.invoke(IPC.financeSummary, query),
  listTransactions: (filter) => ipcRenderer.invoke(IPC.listTransactions, filter),
  financeReport: (query) => ipcRenderer.invoke(IPC.financeReport, query),
  setTransactionCategory: (id, categoryId) => ipcRenderer.invoke(IPC.setTransactionCategory, id, categoryId),
  listRules: () => ipcRenderer.invoke(IPC.listRules),
  addRule: (rule) => ipcRenderer.invoke(IPC.addRule, rule),
  deleteRule: (id) => ipcRenderer.invoke(IPC.deleteRule, id),
  exportTransactionsCsv: (filter) => ipcRenderer.invoke(IPC.exportTransactionsCsv, filter),
  exportReportCsv: (query) => ipcRenderer.invoke(IPC.exportReportCsv, query),
  inventory: () => ipcRenderer.invoke(IPC.inventory),
  disenchants: (query) => ipcRenderer.invoke(IPC.disenchants, query),
  markets: () => ipcRenderer.invoke(IPC.markets),
  searchMarket: (query) => ipcRenderer.invoke(IPC.searchMarket, query),
  marketHeatmap: (market) => ipcRenderer.invoke(IPC.marketHeatmap, market),
  itemDetail: (itemId, market) => ipcRenderer.invoke(IPC.itemDetail, itemId, market),
  itemHourly: (itemId, market) => ipcRenderer.invoke(IPC.itemHourly, itemId, market),
  hourlyList: (market) => ipcRenderer.invoke(IPC.hourlyList, market),
  auctions: () => ipcRenderer.invoke(IPC.auctions),
  professions: (query) => ipcRenderer.invoke(IPC.professions, query),
  alerts: () => ipcRenderer.invoke(IPC.alerts),
  addAlertRule: (rule) => ipcRenderer.invoke(IPC.addAlertRule, rule),
  setAlertRuleEnabled: (id, enabled) => ipcRenderer.invoke(IPC.setAlertRuleEnabled, id, enabled),
  deleteAlertRule: (id) => ipcRenderer.invoke(IPC.deleteAlertRule, id),
  markAlertsRead: () => ipcRenderer.invoke(IPC.markAlertsRead),
  testAlert: () => ipcRenderer.invoke(IPC.testAlert),
  findItems: (text) => ipcRenderer.invoke(IPC.findItems, text),
  goblinState: () => ipcRenderer.invoke(IPC.goblinState),
  setGoblinSettings: (settings) => ipcRenderer.invoke(IPC.setGoblinSettings, settings),
  goblinToday: () => ipcRenderer.invoke(IPC.goblinToday),
  goblinSummary: () => ipcRenderer.invoke(IPC.goblinSummary),
  openGoblinSite: () => ipcRenderer.invoke(IPC.openGoblinSite),
  openPhoneApp: (store) => ipcRenderer.invoke(IPC.openPhoneApp, store),
  openDonation: (place) => ipcRenderer.invoke(IPC.openDonation, place),
  onNavigate: (listener) => {
    const handler = (_event: unknown, screen: string) => listener(screen);
    ipcRenderer.on(IPC.navigate, handler);
    return () => ipcRenderer.removeListener(IPC.navigate, handler);
  },
  onAlerts: (listener) => {
    const handler = () => listener();
    ipcRenderer.on(IPC.alertsChanged, handler);
    return () => ipcRenderer.removeListener(IPC.alertsChanged, handler);
  },
  setupStatus: () => ipcRenderer.invoke(IPC.setupStatus),
  servers: () => ipcRenderer.invoke(IPC.servers),
  license: () => ipcRenderer.invoke(IPC.license),
  checkLicense: () => ipcRenderer.invoke(IPC.checkLicense),
  signIn: () => ipcRenderer.invoke(IPC.signIn),
  signOut: () => ipcRenderer.invoke(IPC.signOut),
  sendSupport: (input) => ipcRenderer.invoke(IPC.sendSupport, input),
  adminCall: (request) => ipcRenderer.invoke(IPC.adminCall, request),
  itemIndex: () => ipcRenderer.invoke(IPC.itemIndex),
  lists: () => ipcRenderer.invoke(IPC.lists),
  backupStatus: () => ipcRenderer.invoke(IPC.backupStatus),
  dataMode: () => ipcRenderer.invoke(IPC.dataMode),
  addonUpdateStatus: () => ipcRenderer.invoke(IPC.addonUpdateStatus),
  addonUpdateCheck: () => ipcRenderer.invoke(IPC.addonUpdateCheck),
  addonUpdateInstall: (paths?: string[]) => ipcRenderer.invoke(IPC.addonUpdateInstall, paths),
  onAddonUpdate: (listener) => {
    const handler = (_event: unknown, status: Parameters<typeof listener>[0]) => listener(status);
    ipcRenderer.on(IPC.addonUpdateChanged, handler);
    return () => ipcRenderer.removeListener(IPC.addonUpdateChanged, handler);
  },
  onAddonInstalled: (listener) => {
    const handler = (_event: unknown, folders: string[]) => listener(folders);
    ipcRenderer.on(IPC.addonInstalled, handler);
    return () => ipcRenderer.removeListener(IPC.addonInstalled, handler);
  },
  restoreBackup: () => ipcRenderer.invoke(IPC.restoreBackup),
  saveList: (list) => ipcRenderer.invoke(IPC.saveList, list),
  renameList: (from, to) => ipcRenderer.invoke(IPC.renameList, from, to),
  deleteList: (name) => ipcRenderer.invoke(IPC.deleteList, name),
  itemTooltip: (itemId) => ipcRenderer.invoke(IPC.itemTooltip, itemId),
  projectCosts: () => ipcRenderer.invoke(IPC.projectCosts),
  openSupportPage: () => ipcRenderer.invoke(IPC.openSupportPage),
  openSupportEmail: () => ipcRenderer.invoke(IPC.openSupportEmail),
  onLicense: (listener) => {
    const handler = (_event: unknown, state: Parameters<typeof listener>[0]) => listener(state);
    ipcRenderer.on(IPC.licenseChanged, handler);
    return () => ipcRenderer.removeListener(IPC.licenseChanged, handler);
  },
  setServer: (key) => ipcRenderer.invoke(IPC.setServer, key),
  onDataChanged: (listener) => {
    const handler = () => listener();
    ipcRenderer.on(IPC.dataChanged, handler);
    return () => ipcRenderer.removeListener(IPC.dataChanged, handler);
  },
  onUpdateStatus: (listener) => {
    const handler = (_event: unknown, status: Parameters<typeof listener>[0]) => listener(status);
    ipcRenderer.on(IPC.updateChanged, handler);
    return () => ipcRenderer.removeListener(IPC.updateChanged, handler);
  },
};

contextBridge.exposeInMainWorld("apedo", api);
