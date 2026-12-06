import { routes, validate, validCombination, uuidPattern } from "./protocol.mjs";

const statusByCode = {
  INVALID_INPUT: 422, UNAUTHENTICATED: 401, NOT_MEMBER: 404, NOT_FOUND: 404,
  NOT_FRIEND: 403, NOT_HOST: 403, DEVICE_NOT_CONTROLLER: 403, SCENE_UNAVAILABLE: 403,
  INVITE_EXPIRED: 410, FEATURE_DISABLED: 403, ASSET_UNSUPPORTED: 422,
  RATE_LIMITED: 429, INTERACTION_COOLDOWN: 429, REQUEST_COOLDOWN: 429,
  ALREADY_IN_ROOM: 409, ROOM_FULL: 409, INVITE_PENDING: 409, INVITE_HANDLED: 409,
  OFFLINE: 409, DEVICE_LIMIT: 409, STALE_VERSION: 409, STALE_FOCUS: 409,
  REQUEST_HANDLED: 409, REQUEST_LIMIT: 409, FRIEND_LIMIT: 409, INCOMING_REQUEST_EXISTS: 409,
  IDEMPOTENCY_MISMATCH: 409, IDEMPOTENCY_EXPIRED: 409, CURSOR_EXPIRED: 409, RESUME_REQUIRED: 409,
  PRICE_REVISION_MISMATCH: 409, WALLET_MISMATCH: 409, PURCHASE_COMMITTED: 409, PURCHASE_PENDING: 409,
  SCENE_FREE: 422
};

const routePatterns = routes.map(([method, path, op, schema]) =>
  ({ method, op, schema, pattern: new RegExp("^/v1"+path.replace("{id}", "([^/]+)")+"$") }));

function bytesToToken(text) {
  return btoa(text).replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function tokenToBytes(token) {
  return atob(token.replace(/-/g, "+").replace(/_/g, "/"));
}

export function createHandler({ url, serviceKey, publicKey, issuer = url + "/auth/v1", staging, origins = [], request = fetch }) {
  function upstream(path, key, init = {}) {
    return request(url + path, {
      ...init,
      headers: { "content-type": "application/json", apikey: key, ...init.headers }
    });
  }

  async function rpc(name, payload) {
    const response = await upstream("/rest/v1/rpc/" + name, serviceKey, {
      method: "POST", headers: { authorization: "Bearer " + serviceKey }, body: JSON.stringify(payload)
    });
    const data = await response.json();
    if (response.ok) return data;
    if (data.message === "RATE_LIMITED") return { error: "RATE_LIMITED", retry_after_seconds: 60 };
    throw new Error("Database service unavailable: " + response.status);
  }

  async function session(auth) {
    if (!/^Bearer [\w.-]+$/.test(auth)) return null;
    const verified = await upstream("/auth/v1/user", publicKey, { headers: { authorization: auth } });
    if (!verified.ok) {
      if (verified.status >= 500) throw new Error("Auth service unavailable");
      return null;
    }
    const user = await verified.json();
    try {
      const payload = JSON.parse(tokenToBytes(auth.slice(7).split(".")[1]));
      if (payload.sub !== user.id || !uuidPattern.test(payload.session_id)
        || payload.iss !== issuer || !(payload.aud === "authenticated" || payload.aud?.includes?.("authenticated"))
        || payload.role !== "authenticated" || payload.exp <= Date.now()/1000) return null;
      return { subject: user.id, auth_session: payload.session_id };
    } catch {
      return null;
    }
  }

  return async function handle(req) {
    const id = crypto.randomUUID();
    const origin = req.headers.get("origin");
    const headers = new Headers({ "cache-control": "no-store", "content-type": "application/json",
      "x-request-id": id, vary: "Origin" });
    if (origin && origins.includes(origin)) {
      headers.set("access-control-allow-origin", origin);
      headers.set("access-control-allow-headers", "authorization, apikey, content-type, idempotency-key");
      headers.set("access-control-allow-methods", "GET, POST, PUT, DELETE, OPTIONS");
    }
    const result = (data, status = 200) => new Response(JSON.stringify({ ...data, server_time: new Date().toISOString() }),
      { status, headers });
    const error = (code, retry, status = statusByCode[code] ?? 503) => {
      if (retry) headers.set("retry-after", String(retry));
      return result({ error: { code, message: code, ...(retry ? { retry_after_seconds: retry } : {}) }, request_id: id }, status);
    };
    try {
      if (req.method === "OPTIONS") return new Response(null, { status: headers.has("access-control-allow-origin") ? 204 : 403, headers });
      const location = new URL(req.url);
      const path = location.pathname.replace(/^(?:\/functions\/v1)?\/co-study(?=\/)/, "");
      const route = routePatterns.find((entry) => req.method === entry.method && entry.pattern.test(path));
      if (!route) return error("NOT_FOUND");
      const entity = path.match(route.pattern)[1];
      if (entity && !uuidPattern.test(entity)) return error("INVALID_INPUT");
      const operation = route.op;
      const anonymous = operation === "login" || operation === "refresh";
      const auth = req.headers.get("authorization") || "";
      const actor = anonymous ? null : await session(auth);
      if (!anonymous && !actor) return error("UNAUTHENTICATED");

      let data;
      if (req.method === "GET") {
        const entries = [...location.searchParams];
        if (new Set(entries.map(([key]) => key)).size !== entries.length) return error("INVALID_INPUT");
        data = Object.fromEntries(entries.map(([key, value]) =>
          [key, key === "limit" && /^\d+$/.test(value) ? Number(value) : value]));
      } else {
        if (location.search) return error("INVALID_INPUT");
        const reader = req.body?.getReader();
        const decoder = new TextDecoder("utf-8", { fatal: true });
        let body = "", size = 0;
        try {
          if (reader) {
            for (let chunk = await reader.read(); !chunk.done; chunk = await reader.read()) {
              size += chunk.value.length;
              if (size > 8192) { await reader.cancel(); return error("INVALID_INPUT", undefined, 413); }
              body += decoder.decode(chunk.value, { stream: true });
            }
            body += decoder.decode();
          }
          data = body ? JSON.parse(body) : {};
        } catch {
          return error("INVALID_INPUT");
        }
      }
      if (!validate(route.schema, data) || !validCombination(operation, data)) return error("INVALID_INPUT");
      if (anonymous) {
        let payload = data;
        if (operation === "login") {
          const login = data.login.normalize("NFKC").trim().toLowerCase();
          if (["demo01", "demo02"].includes(login) && !staging) return error("UNAUTHENTICATED");
          const ip = req.headers.get("cf-connecting-ip") || req.headers.get("x-real-ip") || "unknown";
          const email = await rpc("co_study_login_alias", { alias: login, client_bucket: ip.slice(0, 64) });
          if (email?.error) return error(email.error, email.retry_after_seconds);
          if (!email) return error("UNAUTHENTICATED");
          payload = { email, password: data.password };
        }
        const response = await upstream("/auth/v1/token?grant_type=" + (operation === "login" ? "password" : "refresh_token"), publicKey,
          { method: "POST", body: JSON.stringify(payload) });
        if (response.status === 429) return error("RATE_LIMITED", 60);
        if (response.status >= 500) throw new Error("Auth service unavailable");
        if (!response.ok) return error("UNAUTHENTICATED");
        const { access_token, refresh_token, expires_in, expires_at, token_type } = await response.json();
        return result({ data: { access_token, refresh_token, expires_in, expires_at, token_type } });
      }

      const write = req.method !== "GET" && operation !== "logout";
      const key = req.headers.get("idempotency-key");
      if (write && !uuidPattern.test(key ?? "")) return error("INVALID_INPUT");
      if (entity) data.id = entity;
      if (operation === "heartbeat") data.device_session_id = entity;
      if (data.target_user_id || data.recipient_id) data.target = data.target_user_id || data.recipient_id;
      if (operation === "sync") {
        try {
          const decoded = tokenToBytes(data.after);
          if (!/^\d{1,15}$/.test(decoded) || bytesToToken(decoded) !== data.after) return error("INVALID_INPUT");
          data.after = Number(decoded);
        } catch {
          return error("INVALID_INPUT");
        }
      }
      const answer = await rpc("co_study_api", { ...actor, operation, args: data, request_key: write ? key : null });
      if (answer.error) return error(answer.error, answer.retry_after_seconds);
      if (operation === "logout") {
        const revoked = await upstream("/auth/v1/logout?scope=local", publicKey, { method: "POST", headers: { authorization: auth } });
        if (!revoked.ok && revoked.status !== 401) throw new Error("Auth logout unavailable");
      }
      if (operation === "me") answer.data.env = staging ? "staging" : "production";
      if (operation === "bootstrap") answer.data.cursor = bytesToToken(String(answer.data.cursor));
      if (operation === "sync") answer.data.next_cursor = bytesToToken(String(answer.data.next_cursor));
      if (["search", "friends", "friend_requests", "invites"].includes(operation)) {
        const last = answer.data.at(-1);
        answer.data = { items: answer.data, next_cursor: answer.data.length === (data.limit ?? 20) ? (last.user_id ?? last.id) : null };
      }
      return result(answer);
    } catch {
      console.error(JSON.stringify({ request_id: id, code: "SERVICE_UNAVAILABLE" }));
      return error("SERVICE_UNAVAILABLE");
    }
  };
}
