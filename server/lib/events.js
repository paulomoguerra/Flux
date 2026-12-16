export const MAX_BYTES = 64 * 1024;
export const MAX_EVENTS = 200;
export const MAX_EVENTS_PER_DAY = 20_000;
export const KEEP_DAYS = 90;

// One code word. No spaces or punctuation, so a sentence, name, address or path cannot get in.
const CODE = /^[A-Za-z][A-Za-z0-9_]{0,31}$/;
const VERSION = /^\d{1,3}(\.\d{1,3}){0,2}$/;
const REVISION = /^(dev|[0-9a-f]{7,12})$/;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;

const whole = (value, max) => Number.isInteger(value) && value >= 0 && value <= max;
const only = (object, keys) =>
  object !== null && typeof object === "object" && !Array.isArray(object) && Object.keys(object).every((key) => keys.includes(key));

function readEvent(event) {
  if (!only(event, ["turn", "event", "status", "operation", "code", "ms"])) return null;
  const { turn, event: name, status, operation, code, ms } = event;
  if (!whole(turn, 1_000_000) || ![name, status, operation, code].every((word) => typeof word === "string" && CODE.test(word))) return null;
  if (ms !== undefined && !whole(ms, 86_400_000)) return null;
  return { turn, event: name, status, operation, code, ...(ms === undefined ? {} : { ms }) };
}

/** The batch when every part of it is expected, or null. One wrong field refuses the whole batch. */
export function readBatch(body) {
  if (!only(body, ["schema", "batch", "session", "version", "revision", "system", "events"]) || body.schema !== 1) return null;
  const { batch, session, version, revision, system, events } = body;
  if (![[batch, UUID], [session, UUID], [version, VERSION], [revision, REVISION]].every(([value, shape]) => typeof value === "string" && shape.test(value))) return null;
  if (!whole(system, 999) || !Array.isArray(events) || events.length === 0 || events.length > MAX_EVENTS) return null;
  const read = events.map(readEvent);
  return read.includes(null) ? null : { batch, session, version, revision, system, events: read };
}

/** Answers one request. `store` saves a batch and tells whether the day still had room. Nothing about the sender is read. */
export async function receive(request, store) {
  const answer = (status) => new Response(null, { status, headers: { "cache-control": "no-store" } });
  if (Number(request.headers.get("content-length") ?? 0) > MAX_BYTES) return answer(413);
  const text = await request.text();
  if (Buffer.byteLength(text) > MAX_BYTES) return answer(413);
  let batch = null;
  try {
    batch = readBatch(JSON.parse(text));
  } catch {
    return answer(400);
  }
  if (!batch) return answer(400);
  try {
    return answer((await store(batch)) ? 204 : 429);
  } catch {
    console.error("store failed");
    return answer(503);
  }
}
