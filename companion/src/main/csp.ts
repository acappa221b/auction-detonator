/**
 * The window's Content-Security-Policy, in one place. The main process sends it as a header
 * (index.ts) and the build puts the same text in the page as a <meta> tag (electron.vite.config.ts),
 * because a page loaded from a file gets no HTTP headers. No Electron here: the build imports it.
 *
 * The built app is strict. The dev server (npm run dev) needs an inline script (React fast refresh)
 * and a websocket to localhost: only in dev.
 */
export function contentSecurityPolicy(dev: boolean): string {
  return [
    "default-src 'self'",
    dev ? "script-src 'self' 'unsafe-inline'" : "script-src 'self'",
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:",
    "font-src 'self' data:",
    dev ? "connect-src 'self' ws://localhost:* http://localhost:*" : "connect-src 'self'",
    "object-src 'none'",
    "base-uri 'none'",
    "frame-ancestors 'none'",
  ].join("; ");
}

/** The production policy for a <meta> tag: browsers ignore (and warn about) frame-ancestors there. */
export function metaContentSecurityPolicy(): string {
  return contentSecurityPolicy(false)
    .split("; ")
    .filter((part) => !part.startsWith("frame-ancestors"))
    .join("; ");
}
