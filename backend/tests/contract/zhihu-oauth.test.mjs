import assert from "node:assert/strict";
import test from "node:test";
import { createHandler } from "../../supabase/functions/zhihu-oauth/handler.mjs";

const url = "https://co-study.example";
const root = url + "/functions/v1/zhihu-oauth";
const request = (path, body) => new Request(root + path, body == null ? undefined :
  { method: "POST", body: JSON.stringify(body) });

test("Zhihu callback accepts the Hackathon token envelope and supplies a co-study session only once", async () => {
  let source, publishedProfile, loginType;
  let expectedState, expectedPoll;
  let claimed = false, consumed = false;
  const fetcher = async (target, options) => {
    const { pathname } = new URL(target);
    const reply = value => Response.json(value);
    if (pathname === "/access_token") {
      assert.equal(options.body.get("redirect_uri"), root + "/callback");
      assert.equal(options.body.get("code"), "fixture-code");
      return reply({ code: 20000, Data: { access_token: "zhihu-fixture" } });
    }
    if (pathname === "/user") {
      assert.equal(options.headers.Authorization, "Bearer zhihu-fixture");
      return reply({ hash_id: "fixture-subject", fullname: "知乎测试用户", avatar_path: "https://pic1.zhimg.com/avatar.jpg" });
    }
    const args = JSON.parse(options.body);
    if (pathname.endsWith("/co_study_zhihu_attempt")) {
      switch (args.action) {
        case "start": source = args; return reply(true);
        case "claim":
          if (claimed || args.state_digest !== expectedState) return reply(false);
          claimed = true;
          return reply(true);
        case "complete": publishedProfile = args.profile; return reply(true);
        case "poll":
          if (consumed || args.poll_digest !== expectedPoll) return reply({ status: "expired" });
          if (!publishedProfile) return reply({ status: "pending" });
          consumed = true;
          return reply({ status: "authorized", profile: publishedProfile });
      }
    }
    if (pathname.endsWith("/admin/generate_link")) {
      assert.equal(args.type, "magiclink");
      return reply({ id: "fixture-account", email: args.email, hashed_token: "fixture-one-time", verification_type: "signup" });
    }
    if (pathname.endsWith("/co_study_bind_zhihu_profile")) {
      assert.deepEqual(args, { account: "fixture-account", subject: "fixture-subject", display_name: "知乎测试用户", avatar_url: "https://pic1.zhimg.com/avatar.jpg" });
      return reply("fixture-product-account");
    }
    if (pathname === "/auth/v1/verify") {
      loginType = args.type;
      return reply({ user: { id: "fixture-account" }, access_token: "product-access",
        refresh_token: "product-refresh", expires_in: 900 });
    }
    assert.fail(pathname);
  };
  const handle = createHandler({ url, fetcher, appID: "app", appKey: "key", publicKey: "anon", serviceKey: "backend-key" });
  const attempt = await (await handle(request("/attempts", {}))).json();
  const state = new URL(attempt.authorizationURL).searchParams.get("state");
  const digest = async value => Buffer.from(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))).toString("hex");
  expectedState = await digest(state);
  expectedPoll = await digest(attempt.pollToken);
  assert.equal(source.state_digest, expectedState);
  assert.equal(source.poll_digest, expectedPoll);
  const callback = "/callback?authorization_code=fixture-code";
  assert.equal((await handle(request(callback))).status, 400);
  assert.equal((await handle(request(callback + "&state=" + state))).status, 200);
  assert.equal((await handle(request(callback + "&state=" + state))).status, 410);
  const poll = request("/poll", { pollToken: attempt.pollToken });
  const result = await (await handle(poll)).json();
  assert.equal(loginType, "signup");
  assert.deepEqual(result, { status: "authorized", session: {
    access_token: "product-access", refresh_token: "product-refresh", expires_in: 900,
  } });
  assert.equal((await (await handle(request("/poll", { pollToken: attempt.pollToken }))).json()).status, "expired");
});

test("A successful token response still needs an access token", async () => {
  let profileRequested = false;
  const handle = createHandler({
    url, appID: "app", appKey: "key", publicKey: "anon", serviceKey: "backend-key",
    fetcher: async target => {
      const { pathname } = new URL(target);
      if (pathname === "/access_token") return Response.json({ code: 20000, data: { expires_in: 3600 } });
      if (pathname === "/user") profileRequested = true;
      return Response.json(true);
    },
  });
  const response = await handle(request("/callback?authorization_code=fixture&state=" + "a".repeat(64)));
  assert.equal(response.status, 400);
  assert.match(await response.text(), /token-missing-access-token/);
  assert.equal(profileRequested, false);
});

test("Zhihu token errors report only their stage and numeric status", async () => {
  const stages = [];
  const handle = createHandler({
    url, appID: "app", appKey: "fixture-private-key", publicKey: "anon", serviceKey: "backend-key",
    fetcher: async (target, options) => {
      if (new URL(target).pathname === "/access_token") {
        assert.equal(options.body.get("code"), "fixture-alias");
        return Response.json({ code: 10003, message: "fixture-private-key" }, { status: 403 });
      }
      const { action } = JSON.parse(options.body);
      stages.push(action);
      return Response.json(true);
    },
  });
  const response = await handle(request("/callback?code=fixture-alias&state=" + "a".repeat(64)));
  assert.equal(response.status, 400);
  const message = await response.text();
  assert.match(message, /token-http\/403\/10003/);
  assert.doesNotMatch(message, /fixture-(?:private-key|alias)/);
  assert.deepEqual(stages, ["claim", "deny"]);
});
