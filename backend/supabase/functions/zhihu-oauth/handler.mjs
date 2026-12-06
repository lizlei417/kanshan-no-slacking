// The provider exchange and profile validation follow the Mac V0.7 desktop broker.
const segment = "/zhihu-oauth";
const REVISION = "v0.7.1-4";
const tokenPattern = /^[a-f0-9]{64}$/;
const hex = bytes => Array.from(bytes, value => value.toString(16).padStart(2, "0")).join("");
const token = () => hex(crypto.getRandomValues(new Uint8Array(32)));
const hash = async value => hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))));
const headers = { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "X-Content-Type-Options": "nosniff" };
const json = (data, status = 200) => Response.json(data, { status, headers });
const page = (message, status) => new Response(message, { status, headers: { ...headers, "Content-Type": "text/plain; charset=utf-8" } });

class ProviderFailure extends Error {
  constructor(stage, reason, status, code) {
    super(`${stage}-${reason}`);
    this.status = status;
    this.code = Number.isSafeInteger(code) ? code : undefined;
  }
}

export function createHandler({ url, serviceKey, publicKey, appID, appKey, fetcher = fetch,
  tokenTimeout = 50_000, profileTimeout = 15_000, region }) {
  const redirect = `${url}/functions/v1${segment}/callback`;
  const configured = Boolean(url && serviceKey && publicKey && appID && appKey);
  const backend = async (path, body, key = serviceKey) => {
    const response = await fetcher(url + path, {
      method: "POST",
      headers: { apikey: key, Authorization: "Bearer " + key, "Content-Type": "application/json" },
      body: JSON.stringify(body),
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) throw new Error("supabase_request_failed");
    return response.json();
  };
  const attempt = (action, args = {}) => backend("/rest/v1/rpc/co_study_zhihu_attempt", { action, ...args });

  async function providerRequest(stage, endpoint, options) {
    // Successful browser grants can take longer than the original 20 s exchange budget.
    // Keep the combined provider deadlines below the desktop authorization window.
    // A timed-out grant is left for the user to restart; the code is never replayed.
    const budget = stage === "token" ? tokenTimeout : profileTimeout;
    let response;
    try {
      response = await fetcher("https://openapi.zhihu.com/" + endpoint, {
        ...options, redirect: "error", signal: AbortSignal.timeout(budget),
      });
    } catch (failure) {
      // Distinguish our own deadline from a transport error; only this path is a timeout.
      console.warn("Zhihu provider request failed", { stage, timedOut: failure?.name === "TimeoutError" });
      throw new ProviderFailure(stage, failure?.name === "TimeoutError" ? "timeout" : "network");
    }
    let body;
    try { body = await response.json(); } catch {
      throw new ProviderFailure(stage, response.ok ? "response" : "http", response.status);
    }
    if (!response.ok) throw new ProviderFailure(stage, "http", response.status, body?.code);
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new ProviderFailure(stage, "response");
    if (Object.hasOwn(body, "code") && body.code !== 20000) {
      throw new ProviderFailure(stage, "provider", response.status, body.code);
    }
    // The official Hackathon sample accepts flat payloads and both wrapper casings.
    return [body.data, body.Data, body].find(value => value && typeof value === "object" && !Array.isArray(value));
  }

  async function authorizedProfile(code) {
    const credential = await providerRequest("token", "access_token", {
      method: "POST",
      body: new URLSearchParams({ app_id: appID, app_key: appKey, grant_type: "authorization_code", redirect_uri: redirect, code }),
    });
    if (typeof credential?.access_token !== "string" || !credential.access_token.trim()) {
      throw new ProviderFailure("token", "missing-access-token");
    }
    // Use the token once to fetch the verified identity. The returned desktop session has its own expiry.
    if (credential.token_type != null &&
        (typeof credential.token_type !== "string" || credential.token_type.toLowerCase() !== "bearer")) {
      throw new ProviderFailure("token", "unsupported-type");
    }
    const profile = await providerRequest("profile", "user", {
      headers: { Authorization: "Bearer " + credential.access_token },
    });
    if (typeof profile?.hash_id !== "string" || !profile.hash_id.trim() || profile.hash_id.length > 256) {
      throw new ProviderFailure("profile", "identity");
    }
    const name = typeof profile.fullname === "string" ? profile.fullname.trim().slice(0, 100) : "";
    const avatar = typeof profile.avatar_path === "string" && profile.avatar_path.length <= 2048
      && URL.canParse(profile.avatar_path) ? new URL(profile.avatar_path) : null;
    const avatarURL = avatar?.protocol === "https:" && !avatar.username && !avatar.password && !avatar.port
      && /(?:^|\.)(?:zhimg\.com|zhihu\.com)$/.test(avatar.hostname)
      ? avatar.href : null;
    return { subject: profile.hash_id, nickname: name || "知乎用户", avatarURL };
  }

  async function productSession({ subject, nickname, avatarURL }) {
    // This address is allocated internally. The user's public/real email is never used to link an account.
    const email = "zhihu-" + (await hash(subject)).slice(0, 48) + "@accounts.kanshan.invalid";
    const link = await backend("/auth/v1/admin/generate_link", { type: "magiclink", email });
    if (typeof link.hashed_token !== "string" || link.email !== email || typeof link.id !== "string" ||
        !["signup", "magiclink"].includes(link.verification_type)) {
      throw new Error("supabase_link_invalid");
    }
    const profile = { account: link.id, subject, display_name: nickname };
    if (avatarURL) {
      await backend("/rest/v1/rpc/co_study_bind_zhihu_profile", { ...profile, avatar_url: avatarURL });
    } else {
      await backend("/rest/v1/rpc/co_study_bind_zhihu", profile);
    }
    const session = await backend("/auth/v1/verify", { type: link.verification_type, token_hash: link.hashed_token }, publicKey);
    if (session.user?.id !== link.id || typeof session.access_token !== "string" ||
        typeof session.refresh_token !== "string" || !(session.expires_in > 0)) throw new Error("supabase_session_invalid");
    return { access_token: session.access_token, refresh_token: session.refresh_token, expires_in: session.expires_in };
  }

  return async function handle(request) {
    const location = new URL(request.url);
    const route = location.pathname.slice(location.pathname.indexOf(segment) + segment.length);
    if (route === "/project" && request.method === "GET") {
      return page("看山不摸鱼｜知乎黑客松第三季参赛作品\n\n看山不摸鱼是一款面向 Mac 和 Windows 的刘看山桌宠。它在桌面陪伴用户学习和工作，通过专注计时、温和提醒和养成奖励帮助用户坚持，也支持与好友相约共学。「问问看山」提供知乎站内搜索与全网搜索。", 200);
    }
    if (route === "/healthz" && request.method === "GET") {
      // revision lets an operator prove which build is actually serving traffic.
      return json({ status: "ok", oauthReady: configured, revision: REVISION });
    }
    if (request.method === "GET" && route === "/callback") {
      if (!configured) return page("知乎登录服务已部署，应用凭证配置后启用。", 503);
      const states = location.searchParams.getAll("state");
      const codes = [...location.searchParams.getAll("authorization_code"), ...location.searchParams.getAll("code")];
      if (states.length !== 1 || !tokenPattern.test(states[0])) return page("授权状态无效。请从桌宠重新发起。", 400);
      // Tokyo's egress repeatedly timed out against the provider in production.
      // Route the same-origin callback before claiming its one-time state.
      if (region === "ap-northeast-1" && location.searchParams.get("forceFunctionRegion") !== "ap-southeast-1"
          && !location.searchParams.has("error") && codes.length === 1 && codes[0] && codes[0].length <= 2048) {
        const target = new URL(redirect);
        target.search = new URLSearchParams({ state: states[0], authorization_code: codes[0], forceFunctionRegion: "ap-southeast-1" }).toString();
        return new Response(null, { status: 307, headers: { ...headers, Location: target.href } });
      }
      try {
        const state_digest = await hash(states[0]);
        if (!(await attempt("claim", { state_digest }))) return page("授权已结束。请从桌宠重新发起。", 410);
        let stage = "callback";
        try {
          if (location.searchParams.has("error") || codes.length !== 1 || !codes[0] || codes[0].length > 2048) throw new Error("authorization_failed");
          const profile = await authorizedProfile(codes[0]);
          stage = "complete";
          if (!(await attempt("complete", { state_digest, profile }))) return page("授权已结束。请从桌宠重新发起。", 410);
          return page("知乎授权成功。请返回看山不摸鱼。", 200);
        } catch (failure) {
          const step = failure instanceof ProviderFailure ? failure.message : stage;
          const { status, code } = failure instanceof ProviderFailure ? failure : {};
          console.warn("Zhihu OAuth callback failed", { step, status, code });
   // A failure after "complete" already published a valid profile; denying the
   // attempt there would discard a successful authorization.
   if (stage !== "complete") await attempt("deny", { state_digest });
          const diagnostic = [step, status, code].filter(value => value !== undefined).join("/");
          return page(`知乎授权未完成（${diagnostic}）。请从桌宠重新发起。`, 400);
        }
      } catch {
        return page("登录服务暂不可用。", 503);
      }
    }
    if (request.method !== "POST" || !["/attempts", "/poll", "/cancel"].includes(route)) return json({ error: "not_found" }, 404);
    if (!configured) return json({ error: "oauth_not_configured" }, 503);
    try {
      if (route === "/attempts") {
        const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
        const state = token(), pollToken = token();
        if (!(await attempt("start", { state_digest: await hash(state), poll_digest: await hash(pollToken), client_bucket: await hash(ip) }))) {
          return json({ error: "rate_limited" }, 429);
        }
        const authorizationURL = new URL("https://openapi.zhihu.com/authorize");
        authorizationURL.search = new URLSearchParams({ app_id: appID, response_type: "code", redirect_uri: redirect, state }).toString();
        return json({ authorizationURL: authorizationURL.href, pollToken });
      }
      const reader = request.body?.getReader();
      if (!reader) return json({ error: "invalid_request" }, 400);
      const decoder = new TextDecoder();
      let raw = "", bytes = 0;
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        bytes += value.byteLength;
        if (bytes > 128) {
          await reader.cancel();
          return json({ error: "invalid_request" }, 400);
        }
        raw += decoder.decode(value, { stream: true });
      }
      raw += decoder.decode();
      let body;
      try { body = JSON.parse(raw); } catch { return json({ error: "invalid_request" }, 400); }
      if (typeof body?.pollToken !== "string" || !tokenPattern.test(body.pollToken)) return json({ error: "invalid_request" }, 400);
      const poll_digest = await hash(body.pollToken);
      if (route === "/cancel") {
        await attempt("cancel", { poll_digest });
        return json({ status: "canceled" });
      }
      const result = await attempt("poll", { poll_digest });
      if (result.status !== "authorized") return json(result);
      return json({ status: "authorized", session: await productSession(result.profile) });
    } catch {
      return json({ error: "service_unavailable" }, 503);
    }
  };
}
