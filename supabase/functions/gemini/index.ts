// Proxies Gemini generateContent so the API key stays on the server.
// Deploy: supabase secrets set GEMINI_API_KEY=... && supabase functions deploy gemini
import { createClient } from "@supabase/supabase-js";

import { createHandler } from "./handler.ts";

function defaultKey(dictionaryVar: string, legacyVar: string): string {
  const dictionary = Deno.env.get(dictionaryVar);
  if (dictionary) {
    const key = (JSON.parse(dictionary) as Record<string, string>)["default"];
    if (key) return key;
  }
  const legacy = Deno.env.get(legacyVar);
  if (!legacy) throw new Error(`Neither ${dictionaryVar} nor ${legacyVar} is set`);
  return legacy;
}

const url = Deno.env.get("SUPABASE_URL")!;
const auth = createClient(url, defaultKey("SUPABASE_PUBLISHABLE_KEYS", "SUPABASE_ANON_KEY"), {
  auth: { persistSession: false, autoRefreshToken: false },
});
const admin = createClient(url, defaultKey("SUPABASE_SECRET_KEYS", "SUPABASE_SERVICE_ROLE_KEY"), {
  auth: { persistSession: false, autoRefreshToken: false },
});

const dailyLimit = Number.parseInt(Deno.env.get("AI_DAILY_LIMIT") ?? "", 10);

Deno.serve(
  createHandler({
    apiKey: Deno.env.get("GEMINI_API_KEY"),
    model: Deno.env.get("GEMINI_MODEL") ?? "gemini-flash-latest",
    dailyLimit: Number.isFinite(dailyLimit) && dailyLimit > 0 ? dailyLimit : 50,
    async getUserId(accessToken) {
      const { data, error } = await auth.auth.getUser(accessToken);
      return error || !data.user ? null : data.user.id;
    },
    async consumeQuota(userId, limit) {
      const { data, error } = await admin.rpc("consume_ai_quota", { p_user_id: userId, p_limit: limit });
      if (error) throw error;
      return data === true;
    },
    fetch,
  }),
);
