export interface Env {
  SEARCH_DB: D1Database;
  ZHIHU_ACCESS_SECRET?: string;
  ZHIHU_PROVIDER_FREE_ONLY?: string;
}

type Mode = "zhihu_search" | "global_search";
type Payload = Record<string, unknown>;

class SearchError extends Error {
  constructor(readonly status: number, readonly code: number, readonly stage?: string) {
    super("Search request failed");
  }
}

export function json(body: unknown, status = 200): Response {
  return Response.json(body, {
    status,
    headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" },
  });
}

function record(value: unknown): Payload {
  if (typeof value === "object" && value !== null && !Array.isArray(value)) return value as Payload;
  throw new SearchError(502, 90002);
}

export function secret(env: Env): string {
  const value = env.ZHIHU_ACCESS_SECRET?.trim();
  if (!value || /[\x00-\x1f\x7f]/.test(value) || !env.SEARCH_DB) throw new SearchError(503, 90001);
  return value;
}

function query(request: Request, search: boolean): { mode: Mode; term: string } {
  const url = new URL(request.url);
  const { searchParams: params } = url;
  const mode = params.get("mode");
  if (mode !== "zhihu_search" && mode !== "global_search") throw new SearchError(400, 10001);
  const term = params.get("q")?.trim() ?? "";
  if (params.size !== (search ? 2 : 1) || params.getAll("mode").length !== 1 ||
      (search && (!term || [...term].length > 300 || /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(term)))) {
    throw new SearchError(400, 10001);
  }
  return { mode, term };
}

async function upstream(path: "quota" | Mode, params: Record<string, string>, bearer: string): Promise<unknown> {
  const url = new URL(path === "quota" ? "/api/v1/quota" : "/api/v1/content/" + path,
    "https://developer.zhihu.com");
  url.search = new URLSearchParams(params).toString();
  const signal = AbortSignal.timeout(8000);
  let response: Response;
  let body: unknown;
  try {
    response = await fetch(url, {
      redirect: "manual",
      signal,
      headers: {
        Authorization: "Bearer " + bearer,
        "X-Request-Timestamp": String(Math.floor(Date.now() / 1000)),
        "Content-Type": "application/json",
      },
    });

  } catch {
    if (signal.aborted) throw new SearchError(504, 90004);
    throw new SearchError(502, 90002, "upstream-connection");
  }
  if (response.status === 401 || response.status === 403) throw new SearchError(401, 20001);
  if (response.status === 429) throw new SearchError(429, 30001);
  if (response.status === 400) throw new SearchError(400, 10001);
  if (!response.ok) throw new SearchError(502, 90002, "upstream-http-" + response.status);
  try {
    body = await response.json();
  } catch {
    if (signal.aborted) throw new SearchError(504, 90004);
    throw new SearchError(502, 90002, "upstream-json");
  }
  const result = record(body);
  switch (result.Code) {
    case 0: return result.Data;
    case 10001: throw new SearchError(400, 10001);
    case 20001: throw new SearchError(401, 20001);
    case 30001:
    case 30002:
    case 30003: throw new SearchError(429, 30001);
    default: throw new SearchError(502, 90002, "upstream-business");
  }
}

async function freeQuota(mode: Mode, bearer: string): Promise<number> {
  const data = await upstream("quota", { APIIDs: mode }, bearer);
  if (!Array.isArray(data)) throw new SearchError(502, 90002, "quota-data");
  const entry = data.map(record).find(row => row.APIID === mode);
  const remaining = entry?.RemainingQuota;
  if (typeof remaining !== "number" || !Number.isSafeInteger(remaining) || remaining < 0) {
    throw new SearchError(502, 90002, "quota-remaining");
  }
  return remaining;
}

function resultItems(data: unknown, mode: Mode, bearer: string) {
  const items = record(data).Items;
  if (!Array.isArray(items)) throw new SearchError(502, 90002, "search-data");
  const results = items.slice(0, 5).flatMap(item => {
    const { Title, ContentText, Url, AuthorName } = record(item);
    if (typeof Title !== "string" || typeof ContentText !== "string" || typeof Url !== "string") return [];
    const url = URL.canParse(Url) ? new URL(Url) : null;
    if (!url || url.protocol !== "https:" || !url.hostname || url.username || url.password) return [];
    if (mode === "zhihu_search" && url.hostname !== "zhihu.com" && !url.hostname.endsWith(".zhihu.com")) return [];
    if (Title.includes(bearer) || ContentText.includes(bearer) || Url.includes(bearer) ||
        (typeof AuthorName === "string" && AuthorName.includes(bearer))) return [];
    return [{ Title, ContentText, Url, ...(typeof AuthorName === "string" ? { AuthorName } : {}) }];
  });
  if (items.length && !results.length) throw new SearchError(502, 90002, "search-results");
  return results;
}

async function acquire(db: D1Database, lease: string) {
  const row = await db.prepare(
    "UPDATE gate SET lease = ?, lease_until = unixepoch()+45 " +
    "WHERE id = 1 AND lease_until <= unixepoch() RETURNING id"
  ).bind(lease).first();
  if (!row) throw new SearchError(429, 30001);
}

async function checkLease(db: D1Database, lease: string) {
  const row = await db.prepare(
    "UPDATE gate SET lease_until = unixepoch()+45 " +
    "WHERE id = 1 AND lease = ? AND lease_until > unixepoch() RETURNING id"
  ).bind(lease).first();
  if (!row) throw new SearchError(429, 30001);
}

export async function handle(context: EventContext<Env, string, unknown>, search: boolean): Promise<Response> {
  const { request, env } = context;
  if (request.method !== "GET") return json({ Code: 10001 }, 405);
  try {
    const { mode, term } = query(request, search);
    if (search && env.ZHIHU_PROVIDER_FREE_ONLY !== "1") throw new SearchError(503, 90001);
    const bearer = secret(env);
    const db = env.SEARCH_DB;
    const lease = crypto.randomUUID();
    await acquire(db, lease);
    let holdLease = false;
    try {
      const remaining = await freeQuota(mode, bearer);
      if (!search) return json({ Code: 0, Data: [{ APIID: mode, RemainingQuota: remaining }] });
      if (remaining === 0) return json({ Code: 30011 });
      await checkLease(db, lease);
      // A dropped upstream connection can still consume quota. Keep the lease until it expires.
      holdLease = true;
      const data = await upstream(mode, { Query: term, Count: "5" }, bearer);
      holdLease = false;
      return json({ Code: 0, Data: { Items: resultItems(data, mode, bearer) } });
    } finally {
      if (!holdLease) {
        await db.prepare("UPDATE gate SET lease = '', lease_until = 0 WHERE id = 1 AND lease = ?")
          .bind(lease).run();
      }
    }
  } catch (error) {
    if (error instanceof SearchError) return json({ Code: error.code, ...(error.stage ? { Stage: error.stage } : {}) }, error.status);
    return json({ Code: 90001 }, 503);
  }
}
