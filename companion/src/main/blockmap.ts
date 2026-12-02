/**
 * A smaller update (03/11/2026): electron-builder writes a ".blockmap" next to each Windows
 * installer: the installer cut into pieces by content, with a checksum per piece. Two versions
 * share most pieces (Electron itself rarely changes), so the new installer is built from the pieces
 * of the old one we still have, and only the other pieces are downloaded (HTTP Range).
 * Example: 0.2.0 to 0.2.2 needed 0.7 MB of 111 MB.
 *
 * The result is checked like a full download (size and SHA-512 of latest.json). Anything odd (no old
 * installer, no blockmap, a server without Range, too many pieces) and the caller downloads it all.
 */
import { closeSync, openSync, readSync, writeSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import type { FetchFn } from "./cloud/client";
import { readCapped } from "./net";

export interface BlockMapFile {
  name: string;
  offset: number;
  checksums: string[];
  sizes: number[];
}

export interface BlockMap {
  version: string;
  files: BlockMapFile[];
}

/** A blockmap is a few hundred KB; past this it is not one. */
export const MAX_BLOCKMAP = 16 * 1024 * 1024;
/** Pieces asked for in one download: past this, downloading it all is simpler. */
export const MAX_RANGES = 400;
/** Two pieces to download this close are asked for in one go (the bytes between come along). */
const JOIN_GAP = 64 * 1024;

export function readBlockMap(data: Uint8Array): BlockMap {
  const parsed = JSON.parse(gunzipSync(data, { maxOutputLength: MAX_BLOCKMAP * 4 }).toString("utf8")) as Partial<BlockMap>;
  const file = parsed.files?.[0];
  if (!parsed.files || parsed.files.length !== 1 || !file || !Array.isArray(file.checksums) || !Array.isArray(file.sizes)
    || file.checksums.length !== file.sizes.length || !file.sizes.every((s) => Number.isInteger(s) && s > 0)
    || !Number.isInteger(file.offset) || file.offset < 0) {
    throw new Error("blockmap: not right");
  }
  return { version: String(parsed.version ?? ""), files: [file] };
}

/** One step of the new file: bytes from the old file, or bytes to download. */
export interface Step {
  kind: "copy" | "fetch";
  /** Where in the old file (copy) or the new file (fetch). */
  from: number;
  size: number;
}

/** The steps that make the new file: same pieces come from the old file, the others are downloaded. */
export function planUpdate(old: BlockMap, next: BlockMap): { steps: Step[]; download: number; size: number } {
  const oldFile = old.files[0];
  const newFile = next.files[0];
  const have = new Map<string, number>();
  let at = oldFile.offset;
  oldFile.checksums.forEach((sum, i) => {
    const key = `${sum}:${oldFile.sizes[i]}`;
    if (!have.has(key)) have.set(key, at);
    at += oldFile.sizes[i];
  });
  const steps: Step[] = [];
  const push = (kind: Step["kind"], from: number, size: number): void => {
    const last = steps[steps.length - 1];
    if (last && last.kind === kind && last.from + last.size === from) last.size += size;
    else steps.push({ kind, from, size });
  };
  let position = newFile.offset;
  if (newFile.offset > 0) push("fetch", 0, newFile.offset); // whatever comes before the pieces
  newFile.checksums.forEach((sum, i) => {
    const size = newFile.sizes[i];
    const from = have.get(`${sum}:${size}`);
    if (from === undefined) push("fetch", position, size);
    else push("copy", from, size);
    position += size;
  });
  // A short copy right after a download is downloaded too: fewer requests, the same bytes.
  const joined: Step[] = [];
  let newAt = 0;
  for (const step of steps) {
    const prev = joined[joined.length - 1];
    const follows = prev?.kind === "fetch" && prev.from + prev.size === newAt;
    if (follows && (step.kind === "fetch" || step.size <= JOIN_GAP)) prev.size += step.size;
    else joined.push(step.kind === "fetch" ? { kind: "fetch", from: newAt, size: step.size } : { ...step });
    newAt += step.size;
  }
  const download = joined.filter((s) => s.kind === "fetch").reduce((n, s) => n + s.size, 0);
  return { steps: joined, download, size: newAt };
}

/**
 * Writes the new file at `target`: copies from `oldPath`, downloads the rest from `url` with Range.
 * Throws when the server does not answer a range (206) with exactly the bytes asked for.
 */
export async function buildFromPieces(
  fetchFn: FetchFn, url: string, oldPath: string, target: string, steps: Step[], onBytes: (bytes: number) => void = () => undefined,
): Promise<void> {
  const ranges = steps.filter((s) => s.kind === "fetch").length;
  if (ranges > MAX_RANGES) throw new Error("too many pieces");
  const old = openSync(oldPath, "r");
  const out = openSync(target, "w");
  try {
    let written = 0;
    for (const step of steps) {
      if (step.kind === "copy") {
        const buffer = Buffer.alloc(Math.min(step.size, 8 * 1024 * 1024));
        let left = step.size;
        let from = step.from;
        while (left > 0) {
          const read = readSync(old, buffer, 0, Math.min(left, buffer.length), from);
          if (read <= 0) throw new Error("old installer: too short");
          writeSync(out, buffer, 0, read, written);
          written += read;
          from += read;
          left -= read;
        }
      } else {
        const response = await fetchFn(url, {
          headers: { Range: `bytes=${step.from}-${step.from + step.size - 1}` },
          signal: AbortSignal.timeout(10 * 60_000),
        });
        if (response.status !== 206) {
          await response.body?.cancel().catch(() => undefined);
          throw new Error(`range: HTTP ${response.status}`);
        }
        const data = await readCapped(response, step.size);
        if (data.length !== step.size) throw new Error("range: wrong size");
        writeSync(out, data, 0, data.length, written);
        written += data.length;
        onBytes(data.length);
      }
    }
  } finally {
    closeSync(old);
    closeSync(out);
  }
}
