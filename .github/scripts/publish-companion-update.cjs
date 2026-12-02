// Puts a new Companion version in the public update folder of the project's Firebase Storage,
// where the installed apps look for it (companion/src/main/updater.ts):
//   updates/companion/AuctionDetonator-Companion-Setup-<version>.exe   (the Windows app downloads this one)
//   updates/companion/AuctionDetonator-Companion-Setup.exe             (fixed name: the public Windows link)
//   updates/companion/AuctionDetonator-Companion-<version>.AppImage    (the Linux app downloads this one)
//   updates/companion/AuctionDetonator-Companion.AppImage              (fixed name: the public Linux link)
//   updates/companion/latest.json                                     (last, so apps never see a half upload)
// latest.json keeps the Windows fields old apps read (version, file, size, sha512, date, notes) and,
// when there is an AppImage, adds "linux": { file, size, sha512 }. Older installers and AppImages
// in the folder are removed after latest.json is up.
//
// Usage (the release workflow, with firebase-admin on NODE_PATH):
//   FIREBASE_SERVICE_ACCOUNT='<service account JSON>' node publish-companion-update.cjs <version> <installer.exe> [notes.md] [--linux <AppImage>]
// The AppImage may also be the 4th argument. Without it only Windows is published (the old usage),
// and latest.json has no "linux" part.
// Prints the public Linux link (when there is an AppImage) and then, on the last line, the public
// link of the fixed-name Windows installer.
"use strict";

const { createHash } = require("node:crypto");
const { readFileSync, statSync, existsSync } = require("node:fs");
const { basename } = require("node:path");

const BUCKET = process.env.APEDO_UPDATE_BUCKET || "auctionatorpedo.firebasestorage.app";
const FOLDER = "updates/companion";
const FIXED_NAME = "AuctionDetonator-Companion-Setup.exe";
const FIXED_LINUX = "AuctionDetonator-Companion.AppImage";
const USAGE = "Usage: publish-companion-update.cjs <x.y.z> <installer.exe> [notes.md] [--linux <AppImage>]";
const OLD_EXE = /^AuctionDetonator-Companion-Setup-.+\.exe$/;
const OLD_APPIMAGE = /^AuctionDetonator-Companion-.+\.AppImage$/;

function publicUrl(file, bucket = BUCKET) {
  return `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(`${FOLDER}/${file}`)}?alt=media`;
}

function fail(message) {
  console.error(message);
  process.exit(1);
}

// Reads the command line. Throws on a bad one (main prints it and stops).
function parseArgs(argv) {
  const positional = [];
  let linux;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--linux") {
      linux = argv[++i];
      if (!linux) throw new Error(USAGE);
    } else if (arg.startsWith("--linux=")) {
      linux = arg.slice("--linux=".length);
    } else if (arg.startsWith("--")) {
      throw new Error(`Unknown option ${arg}. ${USAGE}`);
    } else {
      positional.push(arg);
    }
  }
  if (positional.length > 4) throw new Error(USAGE);
  const [version, installer] = positional;
  let [, , notesFile, fourth] = positional;
  // "<version> <exe> <AppImage>" (no notes) also works.
  if (!fourth && notesFile && /\.AppImage$/.test(notesFile)) [notesFile, fourth] = [undefined, notesFile];
  if (fourth) {
    if (linux) throw new Error(`Two AppImages given. ${USAGE}`);
    linux = fourth;
  }
  if (!version || !/^\d+\.\d+\.\d+$/.test(version)) throw new Error(USAGE);
  if (!installer) throw new Error(USAGE);
  const file = basename(installer);
  if (!/^[A-Za-z0-9._-]+\.exe$/.test(file)) throw new Error(`Bad installer name: ${file}`);
  if (linux !== undefined) {
    const linuxFile = basename(linux);
    const expected = `AuctionDetonator-Companion-${version}.AppImage`;
    if (linuxFile !== expected) throw new Error(`Bad AppImage name: ${linuxFile} (expected ${expected})`);
  }
  return { version, installer, notesFile, linux };
}

function describeFile(path) {
  if (!path || !existsSync(path)) throw new Error(`No file at ${path}`);
  const data = readFileSync(path);
  return { path, file: basename(path), size: statSync(path).size, sha512: createHash("sha512").update(data).digest("hex") };
}

function readNotes(notesFile) {
  return notesFile && existsSync(notesFile) ? readFileSync(notesFile, "utf8").replace(/\r/g, "").trim().slice(0, 2000) : "";
}

// latest.json: the Windows fields stay exactly as old apps read them; "linux" only with an AppImage.
function buildLatest({ version, win, linux, notes, date }) {
  const latest = { version, file: win.file, size: win.size, sha512: win.sha512, date, notes };
  if (linux) latest.linux = { file: linux.file, size: linux.size, sha512: linux.sha512 };
  return latest;
}

// Uploads in a fixed order (latest.json last), then removes the older versions.
// `bucket` is a firebase-admin Storage bucket (or a fake one in the tests).
async function publish(bucket, { version, win, linux, notes, date = new Date().toISOString() }, log = console.log) {
  const binary = { contentType: "application/octet-stream" };
  const fixed = (name) => ({ ...binary, cacheControl: "no-cache", contentDisposition: `attachment; filename="${name}"` });

  // The blockmap (next to the installer): the Companion downloads only the changed pieces. Kept for
  // every version, also the old ones: an update from version X needs X's blockmap (03/11/2026).
  if (existsSync(`${win.path}.blockmap`)) {
    await bucket.upload(`${win.path}.blockmap`, { destination: `${FOLDER}/${win.file}.blockmap`, metadata: binary, resumable: false });
  }
  log(`Uploading ${win.file} (${win.size} bytes)...`);
  await bucket.upload(win.path, { destination: `${FOLDER}/${win.file}`, metadata: binary, resumable: true });
  log(`Uploading ${FIXED_NAME}...`);
  await bucket.upload(win.path, { destination: `${FOLDER}/${FIXED_NAME}`, metadata: fixed(FIXED_NAME), resumable: true });
  if (linux) {
    log(`Uploading ${linux.file} (${linux.size} bytes)...`);
    await bucket.upload(linux.path, { destination: `${FOLDER}/${linux.file}`, metadata: binary, resumable: true });
    log(`Uploading ${FIXED_LINUX}...`);
    await bucket.upload(linux.path, { destination: `${FOLDER}/${FIXED_LINUX}`, metadata: fixed(FIXED_LINUX), resumable: true });
  }
  log("Uploading latest.json...");
  const latest = buildLatest({ version, win, linux, notes, date });
  await bucket.file(`${FOLDER}/latest.json`).save(JSON.stringify(latest, null, 2), {
    resumable: false,
    metadata: { contentType: "application/json", cacheControl: "no-cache, max-age=0" },
  });

  const [files] = await bucket.getFiles({ prefix: `${FOLDER}/` });
  for (const f of files) {
    const name = f.name.slice(FOLDER.length + 1);
    const oldExe = OLD_EXE.test(name) && name !== win.file;
    // Without an AppImage this run leaves the Linux files alone.
    const oldAppImage = Boolean(linux) && OLD_APPIMAGE.test(name) && name !== linux.file;
    if (oldExe || oldAppImage) {
      log(`Removing the old ${name}`);
      await f.delete({ ignoreNotFound: true });
    }
  }
  return latest;
}

async function main() {
  let args;
  try {
    args = parseArgs(process.argv.slice(2));
  } catch (error) {
    fail(error.message);
  }
  // FIREBASE_STORAGE_EMULATOR_HOST (a local test) needs no key.
  const emulator = Boolean(process.env.FIREBASE_STORAGE_EMULATOR_HOST);
  if (!emulator && !process.env.FIREBASE_SERVICE_ACCOUNT) fail("No FIREBASE_SERVICE_ACCOUNT.");

  const win = describeFile(args.installer);
  const linux = args.linux ? describeFile(args.linux) : undefined;
  const notes = readNotes(args.notesFile);

  const { initializeApp, cert } = require("firebase-admin/app");
  const { getStorage } = require("firebase-admin/storage");
  if (emulator) {
    initializeApp({ projectId: process.env.GCLOUD_PROJECT || "demo-apedo", storageBucket: BUCKET });
  } else {
    const account = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
    initializeApp({ credential: cert(account), storageBucket: BUCKET });
  }
  const bucket = getStorage().bucket();

  await publish(bucket, { version: args.version, win, linux, notes });

  console.log(`Published Companion ${args.version} (sha512 ${win.sha512.slice(0, 16)}...${linux ? `, AppImage ${linux.sha512.slice(0, 16)}...` : ""}).`);
  // The workflow reads these two lines: the Linux link second to last, the Windows link last.
  if (linux) console.log(publicUrl(FIXED_LINUX));
  console.log(publicUrl(FIXED_NAME));
}

module.exports = { parseArgs, describeFile, readNotes, buildLatest, publish, publicUrl, FOLDER, FIXED_NAME, FIXED_LINUX };

if (require.main === module) {
  main().catch((error) => fail(`Publish failed: ${error && error.message ? error.message : error}`));
}
