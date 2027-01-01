// Anonymous usage counts (painting-company row 400): how many painters reach each step on the way
// to painting and paying, with nothing that says who. worker.js routes /v1/counts here; tested by
// `node --test feedback-relay/counts.test.js`.
//
//   POST /v1/counts   {"event": "<one of EVENTS>"}, application/json, at most 256 bytes.
//                     201 {"ok":true}; 400 a malformed body or an event not in EVENTS; 413 too
//                     large; 415 not JSON; 429 over the rate limit.
//
// A count is an event name and a day (UTC, the day it arrived), nothing else: the app sends no
// identifier, no version, no device and no picture, and the relay keeps no address (COUNT_LIMITER,
// wrangler.toml, brakes floods per address and forgets it). The app sends each event but
// print-bought once on a device (UsageCounts.swift), so a day's number is painters, not taps.
// Each day's tally lives in its own Durable Object (Tally, SQLite-backed, named by the date).
//
// Once a day (worker.js's scheduled handler) the last three finished days are written to the
// feedback repository as counts/<yyyy-mm-dd>.json ({"day", "counts": {"<event>": n}}), through
// the Contents API with FEEDBACK_GITHUB_TOKEN; a day already written the same is left alone, so a
// day a run missed is written by the next.

import { Buffer } from "node:buffer";

const COUNTS_PATH = "/v1/counts";
const MAX_COUNT = 256;
const DAY_MS = 24 * 3600 * 1000;
const DAYS_WRITTEN = 3;

export const EVENTS = [
  "first-launch",
  "first-painting-started",
  "first-painting-finished",
  "paywall-seen",
  "print-page-opened",
  "print-bought",
];

export function routesCounts(pathname) {
  return pathname === COUNTS_PATH;
}

export async function handleCounts(request, env) {
  if (request.method !== "POST") return bare(405, { allow: "POST" });
  if (!env.TALLIES) return bare(500);
  if (!(await allowed(env.COUNT_LIMITER, request.headers.get("cf-connecting-ip") ?? "unknown"))) return bare(429);
  if (!/^application\/json\b/i.test(request.headers.get("content-type") ?? "")) return bare(415);
  const length = request.headers.get("content-length");
  if (length !== null && Number(length) > MAX_COUNT) return bare(413);
  const text = await readCapped(request, MAX_COUNT);
  if (text === null) return bare(413);
  let body;
  try {
    body = JSON.parse(text);
  } catch {
    return bare(400);
  }
  if (typeof body?.event !== "string" || !EVENTS.includes(body.event)) return bare(400);
  const day = new Date().toISOString().slice(0, 10);
  const added = await stub(env, day).fetch("https://tally/add", { method: "POST", body: body.event });
  if (!added.ok) return bare(502);
  return json(201, { ok: true });
}

/** Writes the last finished days' tallies to the feedback repository; the number written. */
export async function writeCounts(env, deps = {}) {
  if (!env.TALLIES || !env.FEEDBACK_REPO || !env.FEEDBACK_GITHUB_TOKEN) return 0;
  const now = (deps.now ?? Date.now)();
  const fetcher = deps.fetch ?? fetch;
  let written = 0;
  for (let back = 1; back <= DAYS_WRITTEN; back++) {
    const day = new Date(now - back * DAY_MS).toISOString().slice(0, 10);
    try {
      const counts = await (await stub(env, day).fetch("https://tally/counts")).json();
      const content = `${JSON.stringify({ day, counts: ordered(counts) }, null, 2)}\n`;
      if (await putFile(env, fetcher, `counts/${day}.json`, content, `Counts ${day}`)) written++;
    } catch (error) {
      console.error(`Writing the counts of ${day} failed: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  return written;
}

/** Every event, in EVENTS' order, zero where none came. */
function ordered(counts) {
  return Object.fromEntries(EVENTS.map((event) => [event, Number(counts?.[event] ?? 0)]));
}

/** Puts `content` at `path` unless it is there already; true when it wrote. */
async function putFile(env, fetcher, path, content, message) {
  const url = `https://api.github.com/repos/${env.FEEDBACK_REPO}/contents/${path}`;
  const headers = {
    authorization: `Bearer ${env.FEEDBACK_GITHUB_TOKEN}`,
    accept: "application/vnd.github+json",
    "x-github-api-version": "2022-11-28",
    "user-agent": "moonlight-feedback-relay",
  };
  const encoded = Buffer.from(content).toString("base64");
  const existing = await fetcher(url, { headers });
  let sha;
  if (existing.ok) {
    const file = await existing.json();
    if (String(file.content ?? "").replace(/\s/g, "") === encoded) return false;
    sha = file.sha;
  } else if (existing.status !== 404) {
    throw new Error(`GET answered ${existing.status}`);
  }
  const put = await fetcher(url, {
    method: "PUT",
    headers: { ...headers, "content-type": "application/json" },
    body: JSON.stringify({ message, content: encoded, ...(sha ? { sha } : {}) }),
  });
  if (!put.ok) throw new Error(`PUT answered ${put.status}`);
  return true;
}

function stub(env, day) {
  return env.TALLIES.get(env.TALLIES.idFromName(day));
}

/** The body as text, or null once it passes `limit` bytes. */
async function readCapped(request, limit) {
  if (!request.body) return "";
  const reader = request.body.getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > limit) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let at = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, at);
    at += chunk.byteLength;
  }
  return new TextDecoder().decode(bytes);
}

async function allowed(limiter, key) {
  if (!limiter) return true;
  try {
    return (await limiter.limit({ key })).success;
  } catch {
    return true;
  }
}

function bare(status, headers) {
  return new Response(null, { status, headers });
}

function json(status, value) {
  return new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json" } });
}

/**
 * One day's tally, a Durable Object named by its date: the count of each event. Its input gate
 * holds other requests while one reads and writes its storage, so counts never race.
 *   POST https://tally/add      the event as the body
 *   GET  https://tally/counts   {"<event>": n}
 */
export class Tally {
  constructor(state) {
    this.storage = state.storage;
  }

  async fetch(request) {
    const { pathname } = new URL(request.url);
    if (pathname === "/add" && request.method === "POST") {
      const event = await request.text();
      if (!EVENTS.includes(event)) return bare(400);
      const counts = (await this.storage.get("counts")) ?? {};
      counts[event] = (counts[event] ?? 0) + 1;
      await this.storage.put("counts", counts);
      return json(201, { ok: true });
    }
    if (pathname === "/counts" && request.method === "GET") return json(200, (await this.storage.get("counts")) ?? {});
    return bare(404);
  }
}
