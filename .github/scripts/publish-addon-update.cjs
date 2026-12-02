// Puts a new addon version in the public update folder of the project's Firebase Storage, where the
// Companion looks for it (companion/src/main/addon-updater.ts) and installs it into WoW: Forever:
//   updates/addon/AuctionDetonator-<version>.json.gz   (every file of the packaged addon, base64)
//   updates/addon/AuctionDetonator-<version>.files.json.gz  (the list of files with their SHA-256)
//   updates/addon/files/<SHA-256>                      (each file, only the new ones)
//   updates/addon/latest.json                         (last, so apps never see a half upload)
// The Cloudflare copy (publish-r2.cjs) gets the same files; its Worker reads latest.json from here and
// copies any file it is missing, so both always agree (03/11/2026).
// Older packages in the folder are removed.
//
// Usage (the release workflow, after the packager, with firebase-admin on NODE_PATH):
//   FIREBASE_SERVICE_ACCOUNT='<service account JSON>' node publish-addon-update.cjs <version> <addon folder> [notes.md]
//   node publish-addon-update.cjs --pack <version> <addon folder> <out.json.gz>   (only builds the file: tests)
"use strict";

const { createHash } = require("node:crypto");
const { readFileSync, readdirSync, existsSync, writeFileSync } = require("node:fs");
const { join, relative, sep } = require("node:path");
const { gzipSync } = require("node:zlib");

const BUCKET = process.env.APEDO_UPDATE_BUCKET || "auctionatorpedo.firebasestorage.app";
const FOLDER = "updates/addon";
const VERSION = /^\d+\.\d+\.\d+(-[A-Za-z0-9.]+)?$/;
const SAFE_PATH = /^[A-Za-z0-9_][A-Za-z0-9 _.()-]*(\/[A-Za-z0-9_][A-Za-z0-9 _.()-]*)*$/;
const MAX_FILES = 2000;
const MAX_BYTES = 64 * 1024 * 1024;

function fail(message) {
  console.error(message);
  process.exit(1);
}

function walk(dir, root, out) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const full = join(dir, entry.name);
    if (entry.isDirectory()) walk(full, root, out);
    else if (entry.isFile()) {
      const path = relative(root, full).split(sep).join("/");
      if (!SAFE_PATH.test(path)) fail(`Unsafe file name in the addon: ${path}`);
      out[path] = readFileSync(full).toString("base64");
    }
  }
  return out;
}

/** The package: { v, name, version, files: { "Core/Compat.lua": base64 } }, gzipped. */
function pack(version, folder) {
  if (!VERSION.test(version)) fail(`Bad version ${version}`);
  if (!existsSync(join(folder, "AuctionDetonator.toc"))) fail(`No AuctionDetonator.toc in ${folder}`);
  const files = walk(folder, folder, {});
  const count = Object.keys(files).length;
  if (count === 0 || count > MAX_FILES) fail(`Bad file count ${count}`);
  const data = gzipSync(JSON.stringify({ v: 1, name: "AuctionDetonator", version, files }), { level: 9 });
  if (data.length > MAX_BYTES) fail("Package too big");
  return data;
}

async function main() {
  const args = process.argv.slice(2);
  if (args[0] === "--pack") {
    const [, version, folder, out] = args;
    writeFileSync(out, pack(version, folder));
    console.log(out);
    return;
  }
  const [rawVersion, folder, notesFile] = args;
  const version = (rawVersion || "").replace(/^v/, "");
  if (!folder || !existsSync(folder)) fail("Usage: publish-addon-update.cjs <version> <addon folder> [notes.md]");
  const emulator = Boolean(process.env.FIREBASE_STORAGE_EMULATOR_HOST);
  if (!emulator && !process.env.FIREBASE_SERVICE_ACCOUNT) fail("No FIREBASE_SERVICE_ACCOUNT.");

  const data = pack(version, folder);
  const file = `AuctionDetonator-${version}.json.gz`;
  const sha512 = createHash("sha512").update(data).digest("hex");
  const notes = notesFile && existsSync(notesFile) ? readFileSync(notesFile, "utf8").replace(/\r/g, "").trim().slice(0, 2000) : "";
  const games = gamesOf(folder);
  const list = manifest(version, folder);
  const latest = {
    version, file, size: data.length, sha512, date: new Date().toISOString(), notes, games,
    manifest: { file: list.file, size: list.data.length, sha512: createHash("sha512").update(list.data).digest("hex") },
  };

  const { initializeApp, cert } = require("firebase-admin/app");
  const { getStorage } = require("firebase-admin/storage");
  if (emulator) {
    initializeApp({ projectId: process.env.GCLOUD_PROJECT || "demo-apedo", storageBucket: BUCKET });
  } else {
    initializeApp({ credential: cert(JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT)), storageBucket: BUCKET });
  }
  const bucket = getStorage().bucket();
  let sent = 0;
  for (const [sha, bytes] of list.contents) {
    const target = bucket.file(`${FOLDER}/files/${sha}`);
    const [there] = await target.exists();
    if (there) continue;
    await target.save(bytes, { contentType: "application/octet-stream", resumable: false, metadata: { cacheControl: "public, max-age=31536000, immutable" } });
    sent++;
  }
  console.log(`${sent} new files of ${list.contents.size}.`);
  await bucket.file(`${FOLDER}/${list.file}`).save(list.data, { contentType: "application/gzip", resumable: false });
  console.log(`Uploading ${file} (${data.length} bytes)...`);
  await bucket.file(`${FOLDER}/${file}`).save(data, { contentType: "application/gzip", resumable: false });
  await bucket.file(`${FOLDER}/latest.json`).save(JSON.stringify(latest, null, 2), {
    contentType: "application/json",
    resumable: false,
    metadata: { cacheControl: "no-cache, max-age=0" },
  });
  const [old] = await bucket.getFiles({ prefix: `${FOLDER}/AuctionDetonator-` });
  for (const f of old) {
    if (f.name !== `${FOLDER}/${file}` && f.name !== `${FOLDER}/${list.file}`) await f.delete({ ignoreNotFound: true });
  }
  console.log(`Published addon ${version}.`);
}

// The list of the package's files with their SHA-256 (03/11/2026): the Companion downloads only
// the files that changed (companion/src/main/addon-updater.ts readManifest). Returns the manifest
// (gzip JSON) and each file's content by its SHA-256.
function manifest(version, folder) {
  const files = walk(folder, folder, {});
  const list = {};
  const contents = new Map();
  for (const [path, base64] of Object.entries(files)) {
    const bytes = Buffer.from(base64, "base64");
    const sha = createHash("sha256").update(bytes).digest("hex");
    list[path] = [sha, bytes.length];
    contents.set(sha, bytes);
  }
  const data = gzipSync(JSON.stringify({ v: 1, name: "AuctionDetonator", version, files: list }), { level: 9 });
  return { data, file: `AuctionDetonator-${version}.files.json.gz`, contents };
}

// The games this version works in, from its TOCs: the Companion installs it into those folders.
function gamesOf(folder) {
  return [["forever", "AuctionDetonator.toc"], ["tbc", "AuctionDetonator_TBC.toc"], ["era", "AuctionDetonator_Vanilla.toc"]]
    .filter(([, toc]) => existsSync(join(folder, toc))).map(([game]) => game);
}

module.exports = { pack, manifest, gamesOf, FOLDER };

if (require.main === module) {
  main().catch((error) => fail(error && error.stack ? error.stack : String(error)));
}
