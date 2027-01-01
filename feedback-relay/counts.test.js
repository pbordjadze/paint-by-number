// Tests of the relay's anonymous usage counts (counts.js), with the Durable Objects and GitHub
// faked. `node --test feedback-relay/counts.test.js`; CI's `core` job runs it.

import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";

import { handle } from "./worker.js";
import { EVENTS, Tally, writeCounts } from "./counts.js";

/** Durable Objects in memory: one Tally a name, each with a Map for storage. */
function tallies() {
  const objects = new Map();
  return {
    idFromName: (name) => name,
    get(id) {
      if (!objects.has(id)) {
        const map = new Map();
        const storage = { get: async (k) => structuredClone(map.get(k)), put: async (k, v) => void map.set(k, structuredClone(v)) };
        objects.set(id, new Tally({ storage }));
      }
      const object = objects.get(id);
      return { fetch: (url, init) => object.fetch(new Request(url, init)) };
    },
  };
}

let env;
beforeEach(() => {
  env = { TALLIES: tallies(), FEEDBACK_REPO: "owner/feedback", FEEDBACK_GITHUB_TOKEN: "token" };
});

function count(body, { type = "application/json" } = {}) {
  return new Request("https://relay.test/v1/counts", {
    method: "POST",
    headers: { "content-type": type, "cf-connecting-ip": "1.2.3.4" },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

async function today() {
  const day = new Date().toISOString().slice(0, 10);
  return (await env.TALLIES.get(day).fetch("https://tally/counts")).json();
}

test("each known event is counted on the day it arrives", async () => {
  for (const event of EVENTS) assert.equal((await handle(count({ event }), env)).status, 201);
  assert.equal((await handle(count({ event: "print-bought" }), env)).status, 201);
  const counts = await today();
  assert.equal(counts["print-bought"], 2);
  assert.equal(counts["first-launch"], 1);
});

test("anything else is refused and counts nothing", async () => {
  assert.equal((await handle(count({ event: "photo" }), env)).status, 400);
  assert.equal((await handle(count({ event: "__proto__" }), env)).status, 400);
  assert.equal((await handle(count("not json"), env)).status, 400);
  assert.equal((await handle(count({ event: "first-launch" }, { type: "text/plain" }), env)).status, 415);
  assert.equal((await handle(count({ event: "first-launch", pad: "x".repeat(300) }), env)).status, 413);
  assert.equal((await handle(new Request("https://relay.test/v1/counts"), env)).status, 405);
  assert.deepEqual(await today(), {});
});

test("a flood is braked", async () => {
  env.COUNT_LIMITER = { limit: async () => ({ success: false }) };
  assert.equal((await handle(count({ event: "first-launch" }), env)).status, 429);
});

test("the finished days are written to the repository, once each", async () => {
  const now = Date.parse("2026-12-30T12:17:00Z");
  await env.TALLIES.get("2026-12-29").fetch("https://tally/add", { method: "POST", body: "paywall-seen" });
  const files = new Map();
  const calls = [];
  const fetcher = async (url, init = {}) => {
    calls.push(`${init.method ?? "GET"} ${url}`);
    const path = new URL(url).pathname.replace("/repos/owner/feedback/contents/", "");
    if ((init.method ?? "GET") === "GET") {
      if (!files.has(path)) return new Response("{}", { status: 404 });
      return new Response(JSON.stringify({ sha: "abc", content: files.get(path) }), { status: 200 });
    }
    files.set(path, JSON.parse(init.body).content);
    return new Response("{}", { status: 201 });
  };
  assert.equal(await writeCounts(env, { now: () => now, fetch: fetcher }), 3);
  const written = JSON.parse(Buffer.from(files.get("counts/2026-12-29.json"), "base64").toString());
  assert.equal(written.day, "2026-12-29");
  assert.equal(written.counts["paywall-seen"], 1);
  assert.equal(written.counts["first-launch"], 0);
  assert.deepEqual(Object.keys(written.counts), EVENTS);
  assert.ok(files.has("counts/2026-12-27.json"));
  // The next run finds them written the same and writes nothing.
  assert.equal(await writeCounts(env, { now: () => now, fetch: fetcher }), 0);
});
