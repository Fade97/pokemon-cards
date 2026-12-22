// Separate Worker for the privately provisioned Develop lab. No access to the contributions DB.
import { sha256Hex } from "./entitlements";

interface BurstEnv {
  BURSTS: R2Bucket;
  UPLOAD_HASH?: string;
  READ_HASH?: string;
}

const LIMIT = 16 * 1024 * 1024;

const headers = { "Cache-Control": "private, no-store" };
const reply = (status: number) => new Response(null, { status, headers });

// One atomic object. 17 big-endian length-prefixed parts: manifest, then eight frame/crop pairs.
// Fixed names and no compression make replays byte-identical across Python and Android.
function valid(body: ArrayBuffer, grading: boolean): boolean {
  const view = new DataView(body);
  let offset = 0;
  function part(max: number) {
    const n = view.getUint32(offset);
    offset += 4;
    if (!n || n > max) throw new RangeError();
    const bytes = new Uint8Array(body, offset, n);
    offset += n;
    return bytes;
  }
  try {
    const doc = JSON.parse(new TextDecoder("utf-8", { fatal: true, ignoreBOM: false }).decode(part(65536)));
    if (grading) {
      if (doc.format !== 1 || doc.kind !== "grading" || typeof doc.id !== "string" ||
          !/^[0-9a-f]{32}$/.test(doc.id) || typeof doc.sample !== "string" ||
          !/^[A-Za-z0-9_-]{1,36}$/.test(doc.sample) || !Number.isSafeInteger(doc.createdAt) ||
          !doc.automatic?.front || !doc.automatic?.back) return false;
      // Front, then back. Each face has diffuse, left and right light, in that order.
      for (let i = 0; i < 6; i++) {
        const img = part(LIMIT);
        if (img[0] !== 255 || img[1] !== 216 || img.at(-2) !== 255 || img.at(-1) !== 217) return false;
      }
      return offset === body.byteLength;
    }
    if (doc.format !== 1 || typeof doc.id !== "string" ||
        !/^\d{8}-\d{6}-[a-zA-Z0-9._-]{1,160}$/.test(doc.id) ||
        !Array.isArray(doc.frames) || doc.frames.length !== 8 ||
        !["normal", "holo", "reverse"].includes(doc.finish) ||
        !["bare", "penny", "double", "toploader", "binder"].includes(doc.holder) ||
        !["room", "torch", "daylight"].includes(doc.light)) return false;
    for (let i = 0; i < 8; i++) {
      for (const kind of ["frame", "crop"]) {
        if (doc.frames[i][kind] !== `${kind}-0${i}.jpg`) return false;
        const img = part(LIMIT);
        if (img[0] !== 255 || img[1] !== 216 || img.at(-2) !== 255 || img.at(-1) !== 217) return false;
      }
    }
    return offset === body.byteLength;
  } catch {
    return false;
  }
}

// The only public Lab resource. Never forward a bucket object or allow a caller-selected key.
async function centering(bucket: R2Bucket): Promise<Response> {
  const file = await bucket.get("profiles/android-centering-v1.json");
  if (!file) return reply(404);
  if (file.size > 1024) return reply(503);
  const doc = await file.json<Record<string, unknown>>().catch(() => null);
  if (!doc || doc.format !== 1) return reply(503);
  const { revision, cards, front, back } = doc;
  if (typeof revision !== "number" || !Number.isSafeInteger(revision) || revision <= 0 ||
      typeof cards !== "number" || !Number.isInteger(cards) || cards < 5 || cards > 1000000 ||
      typeof front !== "number" || !(front >= 0.5 && front <= 1.5) ||
      typeof back !== "number" || !(back >= 0.5 && back <= 1.5)) return reply(503);
  return Response.json({ format: 1, revision, cards, front, back }, { headers });
}

export default {
  async fetch(request: Request, env: BurstEnv): Promise<Response> {
    const url = new URL(request.url);
    if (request.method === "GET" && url.pathname === "/v1/android-centering") return centering(env.BURSTS);
    const upload = request.method === "PUT";
    const expected = upload ? env.UPLOAD_HASH : env.READ_HASH;
    const token = request.headers.get("Authorization")?.match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1];
    if (!expected || !token || await sha256Hex(token) !== expected) return reply(401);

    const route = /^\/v1\/(bursts|grading)(?:\/([0-9a-f]{64}))?$/.exec(url.pathname);
    if (!route) return reply(404);
    const grading = route[1] === "grading";
    const prefix = grading ? "grading-v1/" : "v1/";
    const hash = route[2];
    if (!hash && request.method === "GET") {
      const page = await env.BURSTS.list({ prefix, cursor: url.searchParams.get("cursor") ?? undefined, limit: 500 });
      return Response.json({
        hashes: page.objects.map(o => o.key.slice(prefix.length)),
        cursor: page.truncated ? page.cursor : null,
      }, { headers });
    }
    if (!hash) return reply(404);
    const key = prefix + hash;
    if (request.method === "GET") {
      const object = await env.BURSTS.get(key);
      if (!object) return reply(404);
      return new Response(object.body, { headers: { ...headers, "Content-Type": "application/octet-stream" } });
    }
    if (!upload) return reply(405);
    const length = Number(request.headers.get("Content-Length"));
    if (!Number.isInteger(length) || length < 1 || length > LIMIT) return reply(413);
    const body = await request.arrayBuffer();
    if (body.byteLength !== length || !valid(body, grading)) return reply(422);
    const digest = await crypto.subtle.digest("SHA-256", body);
    if (Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("") !== hash) return reply(422);
    const result = await env.BURSTS.put(key, body, { onlyIf: { etagDoesNotMatch: "*" }, sha256: digest });
    return reply(result ? 201 : 204);
  },
};
