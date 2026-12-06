import { createHandler } from "./handler.mjs";

function required(name: string): string {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing configuration: ${name}`);
  return value;
}

Deno.serve(createHandler({
  url: required("SUPABASE_URL"),
  issuer: Deno.env.get("CO_STUDY_AUTH_ISSUER"),
  serviceKey: required("SUPABASE_SERVICE_ROLE_KEY"),
  publicKey: required("SUPABASE_ANON_KEY"),
  staging: Deno.env.get("CO_STUDY_ENV") === "staging",
  origins: (Deno.env.get("CO_STUDY_WEB_ORIGINS") || "").split(",").map((value) => value.trim()).filter(Boolean)
}));
