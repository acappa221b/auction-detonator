/**
 * Who may talk to the main process: only the app's own page in the main window. No Electron here
 * (index.ts passes the facts in), so the tests can check it.
 */
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";

export interface PageRules {
  /** The dev server (unpackaged app only), or undefined. */
  devUrl: string | undefined;
  /** The bundled page, an absolute file path. */
  rendererFile: string;
  platform?: NodeJS.Platform;
}

function originOf(url: string): string | null {
  try {
    const origin = new URL(url).origin;
    return origin === "null" ? null : origin;
  } catch {
    return null;
  }
}

/** True when the URL is the dev server's page (same scheme, host and port), never a look-alike prefix. */
export function isDevPage(url: string, devUrl: string | undefined): boolean {
  if (!devUrl) return false;
  const want = originOf(devUrl);
  return want !== null && originOf(url) === want;
}

/** Decodes only the valid %XX runs; a lone "%" (a folder named "100%") stays as it is. */
function lenientDecode(text: string): string {
  return text.replace(/(?:%[0-9A-Fa-f]{2})+/g, (run) => {
    try {
      return decodeURIComponent(run);
    } catch {
      return run;
    }
  });
}

/**
 * The file paths a file: URL can stand for. Electron's loadFile may leave a "%" of the folder name
 * unescaped, which makes fileURLToPath throw; so the URL is also read leniently and as it is.
 */
function pathsOf(url: string, platform: NodeJS.Platform): string[] {
  const out: string[] = [];
  try {
    out.push(fileURLToPath(url, { windows: platform === "win32" }));
  } catch {
    // read below
  }
  const match = /^file:\/\/(?:localhost)?(\/[^?#]*)/i.exec(url);
  if (match) {
    for (const raw of [lenientDecode(match[1]), match[1]]) {
      out.push(platform === "win32" ? raw.replace(/^\/([A-Za-z]:)/, "$1").replace(/\//g, "\\") : raw);
    }
  }
  return out;
}

/** True when the URL is the bundled index.html (any #route or ?query is fine). */
export function isBundledPage(url: string, rendererFile: string, platform: NodeJS.Platform = process.platform): boolean {
  if (!url.startsWith("file:")) return false;
  const want = resolve(rendererFile);
  return pathsOf(url, platform).some((path) => {
    const got = resolve(path);
    return platform === "win32" ? got.toLowerCase() === want.toLowerCase() : got === want;
  });
}

/** The page may call the main process: it is the main window's top frame and our own page. */
export function isTrustedPage(isMainFrame: boolean, url: string, rules: PageRules): boolean {
  if (!isMainFrame) return false;
  return rules.devUrl ? isDevPage(url, rules.devUrl) : isBundledPage(url, rules.rendererFile, rules.platform);
}
