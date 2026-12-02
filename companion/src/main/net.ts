/**
 * Reads a response body with a size cap, so a huge (or endless) answer never fills the memory.
 * The Content-Length header is checked first; then the body is read piece by piece and dropped as
 * soon as it passes the cap.
 */

export class TooBigError extends Error {
  constructor() {
    super("response too big");
  }
}

/** The whole body, or a TooBigError when it has more than maxBytes. */
export async function readCapped(response: Response, maxBytes: number): Promise<Uint8Array> {
  const header = response.headers.get("content-length");
  if (header !== null && Number(header) > maxBytes) {
    await response.body?.cancel().catch(() => undefined);
    throw new TooBigError();
  }
  if (!response.body) {
    const data = new Uint8Array(await response.arrayBuffer());
    if (data.length > maxBytes) throw new TooBigError();
    return data;
  }
  const reader = response.body.getReader();
  const parts: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.length;
    if (total > maxBytes) {
      await reader.cancel().catch(() => undefined);
      throw new TooBigError();
    }
    parts.push(value);
  }
  const out = new Uint8Array(total);
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}
