import assert from "node:assert/strict";
import { test } from "node:test";
import { MAX_EVENTS, readBatch, receive } from "../lib/events.js";
import { store } from "../lib/store.js";

const event = { turn: 1, event: "tool", status: "failed", operation: "click", code: "no_field", ms: 120 };
const batch = { schema: 1, batch: "0B7C6C0A-6E0F-4B7B-9C39-2E8C6C1B7A10", session: "7DD596CF-0662-49CC-BD36-28D3F1FC1DA4", version: "1.0", revision: "df93d48", system: 27, events: [event] };
const post = (body) => new Request("https://example.test/api/events", { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body) });

test("a batch of codes is accepted", () => {
  assert.deepEqual(readBatch(batch).events, [event]);
  assert.ok(readBatch({ ...batch, events: [{ ...event, code: "HTTP_5xx", ms: undefined }] }));
});

test("anything that could carry words is refused whole", () => {
  for (const code of ["manda pra Ana", "ana@example.com", "/Users/ana", "https://a.b", "olá", "", "a".repeat(33), 7, null]) {
    assert.equal(readBatch({ ...batch, events: [event, { ...event, code }] }), null, String(code));
  }
  assert.equal(readBatch({ ...batch, events: [{ ...event, text: "oi" }] }), null);
  assert.equal(readBatch({ ...batch, name: "Ana" }), null);
  assert.equal(readBatch({ ...batch, revision: "my-branch" }), null);
  assert.equal(readBatch({ ...batch, session: "ana" }), null);
});

test("sizes are bounded", () => {
  assert.equal(readBatch({ ...batch, events: [] }), null);
  assert.equal(readBatch({ ...batch, events: Array(MAX_EVENTS + 1).fill(event) }), null);
  assert.equal(readBatch({ ...batch, events: [{ ...event, ms: -1 }] }), null);
  assert.equal(readBatch([]), null);
  assert.equal(readBatch(null), null);
});

test("each outcome has its answer, and only good batches reach the store", async () => {
  const kept = [];
  const keep = async (value) => kept.push(value) > 0;
  assert.equal((await receive(post(batch), keep)).status, 204);
  assert.equal((await receive(post("{"), keep)).status, 400);
  assert.equal((await receive(post({ ...batch, schema: 2 }), keep)).status, 400);
  assert.equal((await receive(post("x".repeat(70_000)), keep)).status, 413);
  assert.equal(kept.length, 1);
  assert.equal((await receive(post(batch), async () => false)).status, 429);
  const said = console.error;
  console.error = () => {};
  assert.equal((await receive(post(batch), async () => { throw new Error("postgres://secret"); })).status, 503);
  console.error = said;
});

test("a full day stores nothing", async () => {
  assert.equal(await store(readBatch(batch), async () => [{ accepted: false }]), false);
  assert.equal(await store(readBatch(batch), async () => [{ accepted: true }]), true);
});
