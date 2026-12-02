// Copies a new version into the update folder on Cloudflare R2 (r2.cjs), where the Companion looks
// first (companion/src/main/cdn.ts): downloads there cost nothing (03/11/2026). Firebase keeps its
// copy for the apps from before (they read only Firebase).
//
//   node publish-r2.cjs addon <version> <addon folder> [notes.md]
//     updates/addon/files/<SHA-256>                      each file of the addon (only the new ones)
//     updates/addon/AuctionDetonator-<version>.files.json.gz  the list of files (the Companion downloads only what changed)
//     updates/addon/AuctionDetonator-<version>.json.gz   the whole package (for a Companion that cannot use the list)
//     updates/addon/latest.json                          last
//
//   node publish-r2.cjs companion <version> <installer.exe> [notes.md] --linux <AppImage>
//     the installer and its .blockmap (when next to it: the Companion downloads only the changed pieces),
//     the AppImage, the fixed-name copies (the site's links) and latest.json, last.
//
// Without the secrets (r2.cjs) it says so and stops without an error: Firebase still has the version.
"use strict";

const { readFileSync, existsSync } = require("node:fs");
const { basename } = require("node:path");
const { createHash } = require("node:crypto");
const r2 = require("./r2.cjs");

const IMMUTABLE = "public, max-age=31536000, immutable";
const FRESH = "no-cache, max-age=0";

async function addon(store, rawVersion, folder, notesFile, log = console.log) {
  const { pack, manifest, gamesOf, FOLDER } = require("./publish-addon-update.cjs");
  const version = String(rawVersion || "").replace(/^v/, "");
  const data = pack(version, folder);
  const list = manifest(version, folder);
  let sent = 0;
  for (const [sha, bytes] of list.contents) {
    const key = `${FOLDER}/files/${sha}`;
    if (await store.has(key)) continue;
    await store.put(key, bytes, { cacheControl: IMMUTABLE });
    sent++;
  }
  log(`${sent} new files of ${list.contents.size}.`);
  await store.put(`${FOLDER}/${list.file}`, list.data, { contentType: "application/gzip", cacheControl: IMMUTABLE });
  const file = `AuctionDetonator-${version}.json.gz`;
  await store.put(`${FOLDER}/${file}`, data, { contentType: "application/gzip", cacheControl: IMMUTABLE });
  const sha512 = (b) => createHash("sha512").update(b).digest("hex");
  const notes = notesFile && existsSync(notesFile) ? readFileSync(notesFile, "utf8").replace(/\r/g, "").trim().slice(0, 2000) : "";
  const latest = {
    version, file, size: data.length, sha512: sha512(data), date: new Date().toISOString(), notes, games: gamesOf(folder),
    manifest: { file: list.file, size: list.data.length, sha512: sha512(list.data) },
  };
  await store.put(`${FOLDER}/latest.json`, Buffer.from(JSON.stringify(latest, null, 2)), { contentType: "application/json", cacheControl: FRESH });
  log(`Addon ${version} is on R2.`);
  return latest;
}

async function companion(store, argv, log = console.log) {
  const script = require("./publish-companion-update.cjs");
  const args = script.parseArgs(argv);
  const win = script.describeFile(args.installer);
  const linux = args.linux ? script.describeFile(args.linux) : undefined;
  const notes = script.readNotes(args.notesFile);
  const folder = script.FOLDER;
  const fixed = (name) => ({ cacheControl: "public, max-age=300", contentDisposition: `attachment; filename="${name}"` });

  const blockmap = `${args.installer}.blockmap`;
  if (existsSync(blockmap)) {
    await store.put(`${folder}/${win.file}.blockmap`, readFileSync(blockmap), { cacheControl: IMMUTABLE });
  } else {
    log(`No ${basename(blockmap)}: the next update of this version downloads the whole installer.`);
  }
  log(`Uploading ${win.file} (${win.size} bytes)...`);
  const exe = readFileSync(win.path);
  await store.put(`${folder}/${win.file}`, exe, { cacheControl: IMMUTABLE });
  await store.put(`${folder}/${script.FIXED_NAME}`, exe, fixed(script.FIXED_NAME));
  if (linux) {
    log(`Uploading ${linux.file} (${linux.size} bytes)...`);
    const appImage = readFileSync(linux.path);
    await store.put(`${folder}/${linux.file}`, appImage, { cacheControl: IMMUTABLE });
    await store.put(`${folder}/${script.FIXED_LINUX}`, appImage, fixed(script.FIXED_LINUX));
  }
  const latest = script.buildLatest({ version: args.version, win, linux, notes, date: new Date().toISOString() });
  await store.put(`${folder}/latest.json`, Buffer.from(JSON.stringify(latest, null, 2)), { contentType: "application/json", cacheControl: FRESH });
  log(`Companion ${args.version} is on R2.`);
  return latest;
}

async function main() {
  const [kind, ...rest] = process.argv.slice(2);
  const store = r2.client();
  if (!store) {
    console.log("::warning::No R2 secrets (R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY): only Firebase has this version.");
    return;
  }
  if (kind === "addon") await addon(store, rest[0], rest[1], rest[2]);
  else if (kind === "companion") await companion(store, rest);
  else throw new Error("Usage: publish-r2.cjs addon <version> <folder> [notes.md] | companion <version> <exe> [notes.md] --linux <AppImage>");
}

module.exports = { addon, companion };

if (require.main === module) {
  main().catch((error) => {
    console.error(`R2 publish failed: ${error && error.message ? error.message : error}`);
    process.exit(1);
  });
}
