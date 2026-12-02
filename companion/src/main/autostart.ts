/**
 * "Start with the computer" on Linux: a .desktop file in the XDG autostart folder
 * (~/.config/autostart, or $XDG_CONFIG_HOME/autostart) that opens the AppImage hidden in the tray.
 * Only when the app runs as an AppImage (its path is APPIMAGE): a development copy writes nothing.
 * Windows uses app.setLoginItemSettings instead (index.ts).
 */
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { APP_NAME } from "./identity";

export const AUTOSTART_FILE = "auction-detonator-companion.desktop";

/** The autostart file of 0.7.3 and older: removed, so the app never starts twice. */
export const OLD_AUTOSTART_FILE = "auctionatorpedo-companion.desktop";

/** The autostart folder of this user. */
export function autostartDir(env: NodeJS.ProcessEnv = process.env, home: string = homedir()): string {
  const config = env.XDG_CONFIG_HOME && env.XDG_CONFIG_HOME.startsWith("/") ? env.XDG_CONFIG_HOME : join(home, ".config");
  return join(config, "autostart");
}

/** One argument of an Exec line, quoted (Desktop Entry spec: quoting, then the string escapes). */
function execArg(arg: string): string {
  const quoted = `"${arg.replace(/(["`$\\])/g, "\\$1")}"`;
  return quoted.replace(/\\/g, "\\\\").replace(/%/g, "%%");
}

/** The .desktop file that starts this AppImage hidden. */
export function autostartEntry(appImage: string, extraArgs: readonly string[] = []): string {
  if (/[\r\n]/.test(appImage)) throw new Error("bad AppImage path");
  const args = [...extraArgs.filter((a) => /^--[a-z0-9-]+$/.test(a)), "--hidden"].join(" ");
  return [
    "[Desktop Entry]",
    "Type=Application",
    `Name=${APP_NAME}`,
    "Comment=Sync, history and community prices for the Auction Detonator addon",
    `Exec=${execArg(appImage)} ${args}`,
    "Terminal=false",
    "X-GNOME-Autostart-enabled=true",
    "",
  ].join("\n");
}

/**
 * Writes or removes the autostart file. Does nothing without an AppImage path (not an AppImage).
 * Returns what it did.
 */
export function applyLinuxAutostart(
  enabled: boolean,
  appImage: string | undefined,
  options: { dir?: string; extraArgs?: readonly string[] } = {},
): "written" | "removed" | "unchanged" | "skipped" {
  if (!appImage) return "skipped";
  const dir = options.dir ?? autostartDir();
  const file = join(dir, AUTOSTART_FILE);
  rmSync(join(dir, OLD_AUTOSTART_FILE), { force: true });
  if (!enabled) {
    if (!existsSync(file)) return "unchanged";
    rmSync(file, { force: true });
    return "removed";
  }
  const text = autostartEntry(appImage, options.extraArgs);
  try {
    if (readFileSync(file, "utf8") === text) return "unchanged";
  } catch {
    // Not there yet.
  }
  mkdirSync(dir, { recursive: true });
  const temp = `${file}.tmp`;
  writeFileSync(temp, text, { mode: 0o644 });
  renameSync(temp, file);
  return "written";
}
