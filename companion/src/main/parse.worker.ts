/**
 * A worker thread that turns the addon file's text into clean records. Reading a big file takes a
 * while; here it never blocks the main process (so the window never waits for it).
 */
import { parentPort } from "node:worker_threads";
import { normalizeText } from "./ingest";

parentPort?.on("message", (message: { id: number; text: string }) => {
  try {
    parentPort?.postMessage({ id: message.id, result: normalizeText(message.text) });
  } catch (error) {
    parentPort?.postMessage({ id: message.id, error: (error as Error).message });
  }
});
