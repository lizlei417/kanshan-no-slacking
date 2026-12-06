import assert from "node:assert/strict";
import test from "node:test";
import { createHandler } from "../../supabase/functions/zhihu-oauth/handler.mjs";

const url = "https://co-study.example";
const root = url + "/functions/v1/zhihu-oauth";
const state = "b".repeat(64);
const callback = root + "/callback?authorization_code=fixture-code&state=" + state;
const request = path => new Request(path.startsWith("http") ? path : root + path);
const digest = async value =>
  Buffer.from(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))).toString("hex");

// The production openapi.zhihu.com token endpoint answers in 0.9–2.5 s from mainland
// links. An 8 s deadline turned that normal latency into "token-network".
test("A slow token exchange still completes instead of reporting a network failure", async () => {
  const expected = await digest(state);
  let published;
  const handle = createHandler({
    url, appID: "app", appKey: "key", publicKey: "anon", serviceKey: "backend-key",
    fetcher: async (target, options) => {
      const { pathname } = new URL(target);
      if (pathname === "/access_token") {
        // 9.5 s is beyond the previous 8 s deadline and inside the new budget.
 await new Promise(resolve => setTimeout(resolve, 9_500));
        return Response.json({ code: 20000, data: { access_token: "zhihu-fixture", expires_in: 86_400 } });
      }
      if (pathname === "/user") {
 return Response.json({ hash_id: "fixture-subject", fullname: "知乎测试用户" });
      }
      const args = JSON.parse(options.body);
      if (pathname.endsWith("/co_study_zhihu_attempt")) {
 switch (args.action) {
          case "start": return Response.json(true);
          case "claim": return Response.json(args.state_digest === expected);
   case "complete": published = args.profile; return Response.json(true);
   case "deny": throw new Error("a completed authorization must not be denied");
        }
      }
      if (pathname.endsWith("/admin/generate_link")) {
        return Response.json({ id: "fixture-account", email: args.email, hashed_token: "one-time", verification_type: "signup" });
      }
      if (pathname.endsWith("/co_study_bind_zhihu")) return Response.json("fixture-product-account");
      if (pathname === "/auth/v1/verify") {
        return Response.json({ user: { id: "fixture-account" }, access_token: "a", refresh_token: "r", expires_in: 900 });
      }
      assert.fail(pathname);
    },
  });
  const response = await handle(request(callback));
  assert.equal(response.status, 200);
  assert.match(await response.text(), /知乎授权成功/);
  assert.deepEqual(published, { subject: "fixture-subject", nickname: "知乎测试用户", avatarURL: null });
});

test("A genuine provider deadline is reported as a timeout, not a network error", async () => {
  const expected = await digest(state);
  const handle = createHandler({
    url, appID: "app", appKey: "key", publicKey: "anon", serviceKey: "backend-key",
    tokenTimeout: 40, profileTimeout: 40,
    fetcher: async (target, options) => {
      const { pathname } = new URL(target);
      if (pathname === "/access_token") {
        await new Promise((resolve, reject) => {
   const timer = setTimeout(resolve, 5_000);
          options.signal.addEventListener("abort", () => {
     clearTimeout(timer);
            reject(Object.assign(new Error("aborted"), { name: "TimeoutError" }));
   });
 });
      }
      const args = JSON.parse(options.body);
      if (pathname.endsWith("/co_study_zhihu_attempt")) {
        return Response.json(args.action === "claim" ? args.state_digest === expected : true);
      }
      assert.fail(pathname);
    },
  });
  const response = await handle(request(callback));
  assert.equal(response.status, 400);
  assert.match(await response.text(), /token-timeout/);
});

test("healthz exposes a revision so a deploy can be proven live", async () => {
  const handle = createHandler({ url, appID: "app", appKey: "key", publicKey: "anon", serviceKey: "backend-key" });
  const body = await (await handle(request("/healthz"))).json();
  assert.deepEqual(Object.keys(body).sort(), ["oauthReady", "revision", "status"]);
  assert.equal(body.oauthReady, true);
  assert.match(body.revision, /^v0\.7\.1-/);
});


test("The Tokyo callback routes to Singapore before claiming the one-time state", async () => {
  let claims = 0;
  const handle = createHandler({
    url, appID: "app", appKey: "key", publicKey: "anon", serviceKey: "backend-key", region: "ap-northeast-1",
    fetcher: async (target, options) => {
      assert.equal(new URL(target).pathname, "/rest/v1/rpc/co_study_zhihu_attempt");
      assert.equal(JSON.parse(options.body).action, "claim");
      claims++;
      return Response.json(false);
    },
  });
  const response = await handle(request(callback + "&next=https://untrusted.example"));
  assert.equal(response.status, 307);
  const target = new URL(response.headers.get("location"));
  assert.equal(target.origin, new URL(url).origin);
  assert.equal(target.pathname, "/functions/v1/zhihu-oauth/callback");
  assert.equal(target.searchParams.get("state"), state);
  assert.equal(target.searchParams.get("authorization_code"), "fixture-code");
  assert.equal(target.searchParams.get("forceFunctionRegion"), "ap-southeast-1");
  assert.equal(target.searchParams.has("next"), false);
  assert.equal(response.headers.get("Referrer-Policy"), "no-referrer");
  assert.equal(claims, 0);
  assert.equal((await handle(request(target.href))).status, 410);
  assert.equal(claims, 1);
});
