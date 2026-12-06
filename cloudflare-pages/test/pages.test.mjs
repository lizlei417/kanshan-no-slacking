import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { DatabaseSync } from "node:sqlite";
import { pathToFileURL } from "node:url";

function d1(database) {
  class Statement {
    constructor(sql, args = []) {
      this.sql = sql;
      this.args = args;
    }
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

test("Pages search handlers validate the upstream contract, error handling and the atomic search lease", async () => {
  const out = await mkdtemp(join(tmpdir(), "kanshan-pages-"));
  const database = new DatabaseSync(":memory:");
  const originalFetch = globalThis.fetch;
  try {
    const compiled = join(out, "functions.mjs");
    execFileSync("node", ["--input-type=module", "-e",
      'import { build } from "esbuild"; await build({ entryPoints: ["functions/_search.ts"], bundle: true, format: "esm", outfile: process.argv[1] })',
      compiled]);
    const { handle } = await import(pathToFileURL(compiled));
    const requests = [];
    let remaining = 12;
    let unauthorized = false;
    let waitForSearch;
    let enteredSearch;
    const fixture = "fixture-not-a-secret";
    globalThis.fetch = async (input, options) => {
        const request = new Request(input, options);
        const url = new URL(request.url);
        assert.equal(url.origin, "https://developer.zhihu.com");
        assert.equal(request.headers.get("authorization"), "Bearer " + fixture);
        assert.match(request.headers.get("x-request-timestamp"), /^\d{10}$/);
        requests.push(url);
        if (unauthorized) return Response.json({ Code: 20001, Message: fixture });
        if (url.pathname === "/api/v1/quota") {
          return Response.json({ Code: 0, Data: [{ APIID: url.searchParams.get("APIIDs"), RemainingQuota: remaining }] });
        }
        assert.match(url.pathname, /^\/api\/v1\/content\/(zhihu_search|global_search)$/);
        assert.equal(url.searchParams.get("Count"), "5");
        assert.equal(url.searchParams.get("Query"), "中文 C++ & Swift");
        enteredSearch?.();
        if (waitForSearch) await waitForSearch;
        const host = url.pathname.endsWith("zhihu_search") ? "zhuanlan.zhihu.com" : "test.example";
        return Response.json({ Code: 0, Data: { Items: Array.from({ length: 5 }, (_, index) => ({
          Title: "结果 " + index, ContentText: "摘要", AuthorName: "作者", Url: "https://" + host + "/p/" + index,
          PrivateField: fixture,
        })) } });
    };
    database.exec(await readFile("migrations/0001_limits.sql", "utf8"));
    const db = d1(database);
    const call = (path, ip = "192.0.2.1", method = "GET", freeOnly = "1") => handle({
      request: new Request("http://localhost" + path, {
        method, headers: { "CF-Connecting-IP": ip },
      }),
      env: { SEARCH_DB: db, ZHIHU_ACCESS_SECRET: fixture, ZHIHU_PROVIDER_FREE_ONLY: freeOnly },
    }, path.startsWith("/api/search"));
    const search = mode => "/api/search?" + new URLSearchParams({ mode, q: "中文 C++ & Swift" });

    assert.equal((await call("/api/search?mode=anything&q=abc")).status, 400);
    assert.equal((await call("/api/search?mode=zhihu_search&q=abc&url=https://example.com")).status, 400);
    assert.equal((await call(search("zhihu_search"), "192.0.2.1", "POST")).status, 405);
    assert.equal(requests.length, 0);
    const quota = await call("/api/quota?mode=zhihu_search");
    assert.equal((await quota.json()).Data[0].RemainingQuota, 12);
    for (const mode of ["zhihu_search", "global_search"]) {
      const response = await call(search(mode));
      assert.equal(response.status, 200);
      assert.equal(response.headers.get("cache-control"), "no-store");
      const body = await response.text();
      assert.equal(JSON.parse(body).Data.Items.length, 5);
      assert.ok(!body.includes(fixture));
    }
    remaining = 0;
    const count = requests.length;
    assert.deepEqual(await (await call(search("zhihu_search"))).json(), { Code: 30011 });
    assert.equal(requests.length, count + 1);
    assert.deepEqual(await (await call(search("zhihu_search"))).json(), { Code: 30011 });
    assert.equal(requests.length, count + 2);

    remaining = 12;
    unauthorized = true;
    const auth = await call(search("zhihu_search"), "192.0.2.2");
    assert.equal(auth.status, 401);
    assert.deepEqual(await auth.json(), { Code: 20001 });
    unauthorized = false;

    let finish;
    waitForSearch = new Promise(resolve => { finish = resolve; });
    const started = new Promise(resolve => { enteredSearch = resolve; });
    const pending = call(search("zhihu_search"), "192.0.2.3");
    await started;
    assert.equal((await call(search("global_search"), "192.0.2.4")).status, 429);
    finish();
    assert.equal((await pending).status, 200);

    database.exec("UPDATE gate SET calls = 120, searches = 30, next_call = unixepoch()+60 WHERE id = 1");
    for (let attempt = 0; attempt < 6; attempt++) {
      const response = await call(search("zhihu_search"));
      assert.equal(response.status, 200);
    }
    const beforeBlocked = requests.length;
    assert.equal((await call(search("zhihu_search"), "", "GET", "")).status, 503);
    assert.equal(requests.length, beforeBlocked);
  } finally {
    globalThis.fetch = originalFetch;
    database.close();
    await rm(out, { recursive: true, force: true });
  }
});

test("Pages Agent checks official free quota before POST and streams only answer text", async () => {
  const out = await mkdtemp(join(tmpdir(), "kanshan-answer-"));
  const database = new DatabaseSync(":memory:");
  const originalFetch = globalThis.fetch;
  const fixture = "fixture-not-a-secret";
  let remaining = 1;
  let answerCalls = 0;
  let abortSignal;
  let leak = false;
  let slow = false;
  let readerCancelled = false;
  try {
    const entry = join(out, "answer.mjs");
    execFileSync("node", ["--input-type=module", "-e",
      'import { build } from "esbuild"; await build({ entryPoints: ["functions/api/answer.ts"], bundle: true, format: "esm", outfile: process.argv[1] })',
      entry]);
    const { onRequest } = await import(pathToFileURL(entry));
    database.exec(await readFile("migrations/0002_answer_limits.sql", "utf8"));
    database.exec(await readFile("migrations/0003_answer_public.sql", "utf8"));
    const db = d1(database);
    const env = { SEARCH_DB: db, ZHIHU_ACCESS_SECRET: fixture, ZHIHU_ANSWER_ENABLED: "1", ZHIHU_PROVIDER_FREE_ONLY: "1" };
    const encoder = new TextEncoder();
    const event = delta => "data: " + JSON.stringify({ choices: [{ index: 0, delta }] }) + "\n\n";
    globalThis.fetch = async (input, options) => {
      const req = new Request(input, options);
      const url = new URL(req.url);
      assert.equal(url.origin, "https://developer.zhihu.com");
      assert.equal(req.headers.get("Authorization"), "Bearer " + fixture);
      assert.equal(req.redirect, "manual");
      if (url.pathname === "/api/v1/quota") {
        assert.equal(url.searchParams.get("APIIDs"), "zhida_openai");
        return Response.json({ Code: 0, Data: [{ APIID: "zhida_openai", RemainingQuota: remaining }] });
      }
      answerCalls++;
      abortSignal = options.signal;
      assert.equal(url.pathname, "/v1/chat/completions");
      assert.equal(req.method, "POST");
      assert.deepEqual(await req.json(), { model: "zhida-agent", messages: [{ role: "user", content: "费曼学习法" }], stream: true });
      const content = leak ? [fixture.slice(0, 8), fixture.slice(8)] : ["真正的", "中文回答与[引用](https://www.zhihu.com/p/1)。"];
      return new Response(new ReadableStream({
        start(controller) {
          for (const line of [": heartbeat\n\n", event({ reasoning_content: "private thinking" }), ...content.map(text => event({ content: text }))]) {
            const bytes = encoder.encode(line);
            controller.enqueue(bytes.slice(0, bytes.length - 3));
            controller.enqueue(bytes.slice(bytes.length - 3));
          }
          if (!slow) {
            controller.enqueue(encoder.encode("data: [DONE]\n\n"));
            controller.close();
          }
        },
        cancel() { readerCancelled = true; },
      }), { headers: { "Content-Type": "text/event-stream" } });
    };
    const lifecycle = [];
    const call = (ip = "192.0.2.1", body = '{"question":"费曼学习法"}', overrides = {}) => onRequest({
      env: { ...env, ...overrides },
      waitUntil: promise => lifecycle.push(promise),
      request: new Request("https://test.example/api/answer", {
        method: "POST", headers: { "Content-Type": "application/json", "CF-Connecting-IP": ip }, body,
      }),
    });
    assert.equal((await call("192.0.2.1", "{}", { ZHIHU_ANSWER_ENABLED: "0" })).status, 503);
    assert.equal((await call("192.0.2.1", "x".repeat(9000))).status, 413);
    assert.equal((await call("192.0.2.1", '{"question":"x","model":"unauthorized"}')).status, 400);
    // V0.7.1 removes the reserved free-allowance line: the last free unit stays usable.
    const lastUnit = await call();
    assert.equal(lastUnit.status, 200);
    await lastUnit.text();
    await Promise.all(lifecycle.splice(0));
    assert.equal(answerCalls, 1, "the last free unit still produces one generation");
    // Only a genuinely exhausted allowance is refused, so paid balance is never touched.
    remaining = 0;
    assert.deepEqual(await (await call()).json(), { Code: 30011 });
    assert.equal(answerCalls, 1, "an exhausted allowance never calls the generation API");
    await Promise.all(lifecycle.splice(0));
    remaining = 9;
    const response = await call();
    assert.match(response.headers.get("Content-Type"), /text\/event-stream/);
    const normalized = (await response.text()).split("\n").filter(line => line.startsWith("data: "))
      .map(line => JSON.parse(line.slice(6)));
    assert.equal(normalized.map(value => value.delta || "").join(""), "真正的中文回答与[引用](https://www.zhihu.com/p/1)。");
    assert.deepEqual(normalized.at(-1), { done: true });
    assert.equal(answerCalls, 2, "the successful generation above is the second call");
    await Promise.all(lifecycle.splice(0));
    /// The old single-flight gate is gone: a fresh request after a completed answer is served.
    const afterDone = await call();
    assert.equal(afterDone.status, 200);
    await afterDone.text();
    await Promise.all(lifecycle.splice(0));

    // Capacity, not a single-flight lock: with one slot configured, a second concurrent
    // generation is refused while the first is still streaming upstream.
    slow = true;
    const active = await call("192.0.2.2", undefined, { ZHIHU_ANSWER_MAX_CONCURRENCY: "1" });
    const body = active.body.getReader();
    assert.equal((await body.read()).done, false);
    assert.deepEqual(
      await (await call("192.0.2.3", undefined, { ZHIHU_ANSWER_MAX_CONCURRENCY: "1" })).json(),
      { Code: 30001 });
    await body.cancel();
    assert.equal(abortSignal.aborted, true);
    assert.equal(readerCancelled, true);

    database.exec("UPDATE answer_gate SET lease_until=0");
    slow = false;
    leak = true;
    const unsafe = await (await call("192.0.2.5")).text();
    assert.ok(!unsafe.includes(fixture));
    assert.ok(unsafe.includes('"error":90002'));
    // V0.7.1 removes the product-side daily cap: a spent "calls" counter from the closed
    // test period must not refuse anyone, and the schema no longer carries a 3/20 limit.
    database.exec("UPDATE answer_gate SET lease_until=0, calls=6");
    database.exec("DELETE FROM answer_slots");
    assert.notEqual((await call("192.0.2.6")).status, 429);
  } finally {
    globalThis.fetch = originalFetch;
    database.close();
    await rm(out, { recursive: true, force: true });
  }
});
