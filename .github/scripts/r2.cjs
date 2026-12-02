// A small client for Cloudflare R2 (its S3 API, AWS Signature Version 4), with no dependencies:
// put and head. The release workflows copy the update folder there (publish-r2.cjs): downloads from
// R2 cost nothing, while Firebase Storage bills every GB (03/11/2026).
//
// Secrets (R2 > Manage API tokens, "Object Read & Write" on the bucket):
//   R2_ACCOUNT_ID, R2_ACCESS_KEY_ID, R2_SECRET_ACCESS_KEY
"use strict";

const { createHash, createHmac } = require("node:crypto");

const BUCKET = process.env.APEDO_R2_BUCKET || "auction-detonator-updates";

const sha256 = (data) => createHash("sha256").update(data).digest("hex");
const hmac = (key, text) => createHmac("sha256", key).update(text).digest();

// S3 wants every byte but A-Z a-z 0-9 - . _ ~ encoded, and "/" kept in a path.
function encodePath(path) {
  return path.split("/").map((part) => encodeURIComponent(part).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`)).join("/");
}

// Signs a request: returns the Authorization header. `headers` are signed (lower-case names).
function sign({ method, path, headers, payloadHash, keyId, secret, region = "auto", service = "s3", amzDate }) {
  const day = amzDate.slice(0, 8);
  const names = Object.keys(headers).map((n) => n.toLowerCase()).sort();
  const lower = Object.fromEntries(Object.entries(headers).map(([n, v]) => [n.toLowerCase(), String(v).trim()]));
  const canonical = [
    method,
    encodePath(path),
    "",
    names.map((n) => `${n}:${lower[n]}\n`).join(""),
    names.join(";"),
    payloadHash,
  ].join("\n");
  const scope = `${day}/${region}/${service}/aws4_request`;
  const toSign = ["AWS4-HMAC-SHA256", amzDate, scope, sha256(canonical)].join("\n");
  const key = hmac(hmac(hmac(hmac(`AWS4${secret}`, day), region), service), "aws4_request");
  const signature = createHmac("sha256", key).update(toSign).digest("hex");
  return `AWS4-HMAC-SHA256 Credential=${keyId}/${scope}, SignedHeaders=${names.join(";")}, Signature=${signature}`;
}

function client(env = process.env, fetchFn = fetch) {
  const account = env.R2_ACCOUNT_ID;
  const keyId = env.R2_ACCESS_KEY_ID;
  const secret = env.R2_SECRET_ACCESS_KEY;
  if (!account || !keyId || !secret) return null;
  if (!/^[0-9a-f]{32}$/.test(account)) throw new Error("R2_ACCOUNT_ID is not an account id");
  const host = `${account}.r2.cloudflarestorage.com`;

  async function request(method, key, body, extra = {}) {
    const path = `/${BUCKET}/${key}`;
    const payloadHash = body ? sha256(body) : sha256("");
    const amzDate = new Date().toISOString().replace(/[-:]/g, "").replace(/\.\d{3}/, "");
    const signed = { host, "x-amz-content-sha256": payloadHash, "x-amz-date": amzDate };
    const authorization = sign({ method, path, headers: signed, payloadHash, keyId, secret, amzDate });
    const headers = { ...extra, "x-amz-content-sha256": payloadHash, "x-amz-date": amzDate, authorization };
    return fetchFn(`https://${host}${encodePath(path)}`, { method, headers, body });
  }

  return {
    bucket: BUCKET,
    // Uploads one object (a Buffer). Throws unless R2 says yes.
    async put(key, body, { contentType = "application/octet-stream", cacheControl, contentDisposition } = {}) {
      const extra = { "content-type": contentType };
      if (cacheControl) extra["cache-control"] = cacheControl;
      if (contentDisposition) extra["content-disposition"] = contentDisposition;
      const response = await request("PUT", key, body, extra);
      if (!response.ok) throw new Error(`R2 put ${key}: HTTP ${response.status} ${(await response.text()).slice(0, 200)}`);
    },
    // True when the object is there.
    async has(key) {
      const response = await request("HEAD", key);
      if (response.status === 404) return false;
      if (!response.ok) throw new Error(`R2 head ${key}: HTTP ${response.status}`);
      return true;
    },
  };
}

module.exports = { client, sign, encodePath, BUCKET };
