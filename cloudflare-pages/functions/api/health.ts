import { json, secret, type Env } from "../_search";

export const onRequest: PagesFunction<Env> = async ({ request, env }) => {
  if (request.method !== "GET") return json({ status: "method_not_allowed" }, 405);
  try {
    secret(env);
    const state = await env.SEARCH_DB.prepare("SELECT id FROM gate WHERE id = 1").first();
    if (state) return json({ status: "ok" });
  } catch {
    // Health checks never disclose credentials, database details or upstream responses.
  }
  return json({ status: "unavailable" }, 503);
};
