import { createHandler } from "./handler.mjs";

Deno.serve(createHandler({
  url: Deno.env.get("SUPABASE_URL"),
  serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  publicKey: Deno.env.get("SUPABASE_ANON_KEY"),
  appID: Deno.env.get("ZHIHU_OAUTH_APP_ID"),
  appKey: Deno.env.get("ZHIHU_OAUTH_APP_KEY"),
  region: Deno.env.get("SB_REGION"),
}));
