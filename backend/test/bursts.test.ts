import { env } from "cloudflare:workers";
import { expect, it } from "vitest";
import worker from "../src/bursts";
import { sha256Hex } from "../src/entitlements";

const writer = "a".repeat(43), reader = "b".repeat(43);
const config = { BURSTS: env.CONTRIBUTIONS, UPLOAD_HASH: await sha256Hex(writer), READ_HASH: await sha256Hex(reader) };
const endpoint = "https://example.org/v1/bursts";
function send(token: string, suffix = "", body?: ArrayBuffer) {
  return worker.fetch(new Request(endpoint + suffix, {
    method: body ? "PUT" : "GET", headers: { Authorization: "Bearer " + token, "Content-Length": String(body?.byteLength ?? 0) }, body,
  }), config);
}
async function sample(id = "test") {
  const frames = Array.from({ length: 8 }, (_, i) => ({ frame: `frame-0${i}.jpg`, crop: `crop-0${i}.jpg` }));
  const doc = JSON.stringify({ format: 1, id: "20261220-120000-de-" + id, light: "room", holder: "bare", finish: "normal", frames });
  const image = new Uint8Array([0, 0, 0, 4, 255, 216, 255, 217]);
  const size = new ArrayBuffer(4);
  new DataView(size).setUint32(0, doc.length);
  const body = await new Blob([size, doc, ...Array(16).fill(image)]).arrayBuffer();
  const hash = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", body)), b => b.toString(16).padStart(2, "0")).join("");
  return { body, hash };
}

it("isolates writer and reader, deduplicates replays and returns original bytes", async () => {
  const { body, hash } = await sample();
  const path = "/" + hash;
  expect((await send("")).status).toBe(401);
  expect((await send(reader, path, body)).status).toBe(401);
  expect((await send(writer, path, body)).status).toBe(201);
  expect((await send(writer, path, body)).status).toBe(204);
  expect((await send(writer)).status).toBe(401);
  expect((await send(writer, path)).status).toBe(401);
  expect(await (await send(reader)).json()).toEqual({ hashes: [hash], cursor: null });
  expect(await (await send(reader, path)).arrayBuffer()).toEqual(body);
});

it("rejects truncation, bad hashes and extra data", async () => {
  const { body, hash } = await sample("invalid");
  expect((await send(writer, "/" + hash, body.slice(0, -1))).status).toBe(422);
  expect((await send(writer, "/" + "0".repeat(64), body)).status).toBe(422);
  expect((await send(writer, "/" + hash, await new Blob([body, "x"]).arrayBuffer())).status).toBe(422);
  expect((await send(reader, "/" + hash)).status).toBe(404);
});

it("keeps calibration photos separate and requires six ordered images", async () => {
  const doc = JSON.stringify({ format: 1, kind: "grading", id: "c".repeat(32), sample: "A-1",
    createdAt: 123, automatic: { front: {}, back: {} } });
  const image = new Uint8Array([0, 0, 0, 4, 255, 216, 255, 217]);
  const size = new ArrayBuffer(4);
  new DataView(size).setUint32(0, doc.length);
  const bytes = await new Blob([size, doc, ...Array(6).fill(image)]).arrayBuffer();
  const hash = Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)), b => b.toString(16).padStart(2, "0")).join("");
  const path = "/../grading/" + hash;
  expect((await send(writer, "/" + hash, bytes)).status).toBe(422);
  expect((await send(writer, path, bytes.slice(0, -8))).status).toBe(422);
  expect((await send(reader, path, bytes)).status).toBe(401);
  expect((await send(writer, path, bytes)).status).toBe(201);
  expect((await send(writer, path, bytes)).status).toBe(204);
  expect((await send(reader, "/" + hash)).status).toBe(404);
  expect(await (await send(reader, "/../grading")).json()).toEqual({ hashes: [hash], cursor: null });
  expect(await (await send(reader, path)).arrayBuffer()).toEqual(bytes);
});

it("exposes only numeric centering parameters and never allows uploads to the profile", async () => {
  const key = "profiles/android-centering-v1.json";
  const url = "https://example.org/v1/android-centering";
  const get = () => worker.fetch(new Request(url), config);
  const profile = { format: 1, revision: 15, cards: 30, front: 1, back: 1.15 };
  expect((await get()).status).toBe(404);
  await config.BURSTS.put(key, JSON.stringify({ ...profile, records: { private: true } }));
  expect(await (await get()).json()).toEqual(profile);
  expect((await worker.fetch(new Request(url, { method: "PUT", headers: {
    Authorization: "Bearer " + writer,
  } }), config)).status).toBe(404);
  expect((await worker.fetch(new Request(url + "/private"), config)).status).toBe(401);
  expect((await worker.fetch(new Request("https://example.org/v1/grading"), config)).status).toBe(401);
  for (const invalid of ["{", "null", JSON.stringify({ ...profile, back: 2 }),
    JSON.stringify({ ...profile, front: "1" }), JSON.stringify({ ...profile, format: 2 })]) {
    await config.BURSTS.put(key, invalid);
    expect((await get()).status).toBe(503);
  }
  await config.BURSTS.delete(key);
});
