// V0.7.1 AI-answer policy checks: run with `node --test test/answer-policy.test.mjs`.
//
// These pin the release decision to open AI answers to every visitor, including guests:
// no service-wide daily cap, no per-user/device/IP usage cap, no per-source rate limit,
// no single-concurrency bottleneck and no reserved free-allowance line. They also pin the
// cost protection that must survive, so the free allowance is consumed in full while paid
// balance is never touched.
import assert from "node:assert/strict";
import { test } from "node:test";
import { DatabaseSync } from "node:sqlite";
import { build } from "esbuild";
import { mkdir } from "node:fs/promises";
import { pathToFileURL } from "node:url";

const out = new URL("./.answer-policy-build/", import.meta.url).pathname;
await mkdir(out, { recursive: true });
const entry = out + "answer.mjs";
await build({ entryPoints: ["functions/api/answer.ts"], bundle: true, format: "esm", outfile: entry });
const { onRequest } = await import(pathToFileURL(entry));

function d1(database) {
  class Statement {
    constructor(sql, args = []) { this.sql = sql; this.args = args; }
    bind(...args) { return new Statement(this.sql, args); }
    async first() { return database.prepare(this.sql).get(...this.args) ?? null; }
    async run() { return database.prepare(this.sql).run(...this.args); }
    all() { return { results: database.prepare(this.sql).all(...this.args) }; }
  }
  return {
    prepare: sql => new Statement(sql),
    async batch(statements) {
      database.exec("BEGIN");
      try {
        // Real D1 executes every statement eagerly; `all()` is what materialises a row.
        const results = statements.map(statement => statement.all());
        database.exec("COMMIT");
        return results;
      } catch (error) {
        database.exec("ROLLBACK");
        throw error;
      }
    },
  };
}

const schema = await (await import("node:fs/promises")).readFile("migrations/0002_answer_limits.sql", "utf8");
const schema3 = await (await import("node:fs/promises")).readFile("migrations/0003_answer_public.sql", "utf8");

function fresh() {
  const db = new DatabaseSync(":memory:");
  db.exec(schema);
  db.exec(schema3);
  return d1(db);
}

const SSE = "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"看山\"}}]}\n\n" +
  "data: {\"choices\":[{\"index\":0,\"delta\":{\"content\":\"在这\"},\"finish_reason\":\"stop\"}]}\n\n" +
  "data: [DONE]\n\n";

function prepare({ remaining = 50, answer = 200, quotaCode = 0, quotaStatus = 200, hold = false } = {}) {
  const calls = [];
  const gates = [];
  const env = { SEARCH_DB: fresh(), ZHIHU_ACCESS_SECRET: "fixture-secret", ZHIHU_ANSWER_ENABLED: "1", ZHIHU_PROVIDER_FREE_ONLY: "1" };
  globalThis.fetch = async (input) => {
    const url = new URL(input.toString());
    calls.push(url.pathname + url.search);
    if (url.pathname === "/api/v1/quota") {
      return Response.json({ Code: quotaCode, Data: [{ APIID: "zhida_openai", RemainingQuota: remaining }] },
 { status: quotaStatus });
    }
    if (url.pathname === "/v1/chat/completions") {
      if (!hold) return new Response(SSE, { status: answer, headers: { "Content-Type": "text/event-stream" } });
      // An open stream, matching a generation that is still running upstream.
      const body = new ReadableStream({
        start(controller) { gates.push(() => { controller.enqueue(new TextEncoder().encode(SSE)); controller.close(); }); },
      });
      return new Response(body, { status: 200, headers: { "Content-Type": "text/event-stream" } });
    }
    throw new Error("unexpected upstream " + url.pathname);
  };
  const drain = async () => { for (const gate of gates.splice(0)) gate(); };
  return { env, calls, drain };
}

async function answer(env, body = { question: "看山怎么专注" }, headers = {}) {
  const request = new Request("https://fixture-search.pages.dev/api/answer", {
    method: "POST",
    headers: { "Content-Type": "application/json", "CF-Connecting-IP": "203.0.113.9", ...headers },
    body: JSON.stringify(body),
  });
  return onRequest({ request, env, waitUntil() {} });
}

let passed = 0;
const ok = name => { passed++; console.log("  ok  " + name); };
const cases = [];
const section = (name, run) => cases.push([name, run]);

// 1. The old per-source limit was 2 attempts per minute per IP.
section("no per-source / per-minute product cap", async () => {
  const { env } = prepare();
  for (let i = 0; i < 6; i++) {
    const response = await answer(env);
    assert.equal(response.status, 200, "attempt " + i + " status");
    await response.text();
  }
  ok("6 sequential answers from one IP");
});

// 2. The old service-wide daily cap was 3 (QA) / 20 (default).
section("no service-wide daily answer cap", async () => {
  const { env, calls } = prepare();
  for (let i = 0; i < 25; i++) {
    const response = await answer(env);
    assert.equal(response.status, 200, "attempt " + i);
    await response.text();
  }
  assert.equal(calls.filter(c => c.startsWith("/v1/chat/completions")).length, 25);
  ok("25 answers in one Beijing day");
});

// 3. The old code refused when remaining <= reserve(1).
section("free allowance is used in full and paid balance is never touched", async () => {
  let { env } = prepare({ remaining: 1 });
  let response = await answer(env);
  assert.equal(response.status, 200);
  await response.text();
  ok("uses the last unit of official free allowance (remaining = 1)");

  ({ env } = prepare({ remaining: 0 }));
  response = await answer(env);
  assert.equal(response.status, 429);
  assert.equal((await response.json()).Code, 30011);
  ok("stops at zero free allowance instead of billing paid balance");
});

// 4. The old gate allowed exactly one generation in flight service-wide.
section("parallel answers are allowed", async () => {
  const { env } = prepare();
  const held = await Promise.all([0, 1, 2, 3, 4, 5].map(() => answer(env)));
  for (const response of held) assert.equal(response.status, 200, "parallel status");
  await Promise.all(held.map(r => r.text()));
  ok("6 parallel successes");
});

// 5. The capacity guard has to hold, and it must be capacity, not a usage quota.
section("capacity guard bounds concurrency and frees slots", async () => {
  const { env, drain } = prepare({ hold: true });
  env.ZHIHU_ANSWER_MAX_CONCURRENCY = "2";
  const first = await answer(env);
  const second = await answer(env);
  assert.equal(first.status, 200);
  assert.equal(second.status, 200);
  const third = await answer(env);
  assert.equal(third.status, 429, "third concurrent generation must be refused");
  await drain();
  await Promise.all([first.text(), second.text()]);
  // Once the two in-flight generations finish, capacity is free again.
  const fourth = await answer(env);
  assert.equal(fourth.status, 200, "capacity frees up after completions");
  await drain();
  await fourth.text();
  ok("bounds concurrency and frees slots when answers finish");
});

// 6. Cost protection that must survive.
section("official rate-limit answer is still a refusal", async () => {
  const { env } = prepare({ quotaCode: 30001, quotaStatus: 429 });
  const response = await answer(env);
  assert.equal(response.status, 429);
  ok("surfaced as a refusal");
});

// 7. The operator kill switch must still work.
section("operator kill switch still refuses", async () => {
  const { env } = prepare();
  env.ZHIHU_ANSWER_ENABLED = "0";
  const response = await answer(env);
  assert.equal(response.status, 503);
  ok("ZHIHU_ANSWER_ENABLED=0 refuses with 503");
});

section("parallel admissions invoke at most one generation for the last free unit", async () => {
  const { env, calls, drain } = prepare({ remaining: 1, hold: true });
  const responses = await Promise.all(Array.from({ length: 6 }, () => answer(env)));
  assert.equal(responses.filter(response => response.status === 200).length, 1);
  assert.equal(responses.filter(response => response.status === 429).length, 5);
  assert.equal(calls.filter(path => path === "/v1/chat/completions").length, 1);
  await drain();
  await Promise.all(responses.map(response => response.text()));
});

section("provider billing protection is required before making any upstream call", async () => {
  const { env, calls } = prepare();
  delete env.ZHIHU_PROVIDER_FREE_ONLY;
  assert.equal((await answer(env)).status, 503);
  assert.deepEqual(calls, []);
});

for (const [name, run] of cases) test(name, run);
