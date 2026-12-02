// Request handling for the `gemini` Edge Function, kept free of runtime imports so it can be tested offline.

export const MAX_PROMPT_CHARS = 30_000;
export const MAX_IMAGE_BYTES = 8 * 1024 * 1024;
export const ALLOWED_IMAGE_TYPES = new Set([
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/heic",
  "image/heif",
]);

export interface Deps {
  /** Gemini API key, or undefined when the secret is not set. */
  apiKey: string | undefined;
  model: string;
  dailyLimit: number;
  /** Returns the user id for a valid access token, or null. */
  getUserId(accessToken: string): Promise<string | null>;
  /** Counts one request for the user and returns false when the daily limit is reached. */
  consumeQuota(userId: string, limit: number): Promise<boolean>;
  fetch: typeof fetch;
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function error(status: number, code: string): Response {
  return json(status, { error: code });
}

interface ParsedBody {
  prompt: string;
  image?: string;
  mimeType: string;
}

/** Validates the client payload. Returns an error code on failure. */
export function parseBody(body: unknown): ParsedBody | string {
  if (typeof body !== "object" || body === null) return "invalid_body";
  const { prompt, image, mimeType } = body as Record<string, unknown>;
  if (typeof prompt !== "string" || prompt.trim() === "") return "missing_prompt";
  if (prompt.length > MAX_PROMPT_CHARS) return "prompt_too_long";
  if (image === undefined || image === null) return { prompt, mimeType: "image/jpeg" };
  if (typeof image !== "string" || !/^[A-Za-z0-9+/]+={0,2}$/.test(image)) return "invalid_image";
  // Base64 encodes 3 bytes in 4 characters.
  if (Math.floor((image.length * 3) / 4) > MAX_IMAGE_BYTES) return "image_too_large";
  const type = mimeType === undefined ? "image/jpeg" : mimeType;
  if (typeof type !== "string" || !ALLOWED_IMAGE_TYPES.has(type)) return "unsupported_image_type";
  return { prompt, image, mimeType: type };
}

export function createHandler(deps: Deps): (req: Request) => Promise<Response> {
  return async (req) => {
    if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
    if (req.method !== "POST") return error(405, "method_not_allowed");

    const auth = req.headers.get("Authorization") ?? "";
    const token = auth.startsWith("Bearer ") ? auth.slice("Bearer ".length).trim() : "";
    if (!token) return error(401, "unauthorized");
    let userId: string | null;
    try {
      userId = await deps.getUserId(token);
    } catch {
      return error(503, "auth_unavailable");
    }
    if (!userId) return error(401, "unauthorized");

    if (!deps.apiKey) return error(503, "ai_not_configured");

    let raw: unknown;
    try {
      raw = await req.json();
    } catch {
      return error(400, "invalid_body");
    }
    const parsed = parseBody(raw);
    if (typeof parsed === "string") {
      return error(parsed === "image_too_large" ? 413 : 400, parsed);
    }

    let allowed: boolean;
    try {
      allowed = await deps.consumeQuota(userId, deps.dailyLimit);
    } catch {
      return error(503, "quota_unavailable");
    }
    if (!allowed) return error(429, "daily_limit_reached");

    const parts: unknown[] = [{ text: parsed.prompt }];
    if (parsed.image) {
      parts.push({ inline_data: { mime_type: parsed.mimeType, data: parsed.image } });
    }

    let upstream: Response;
    try {
      upstream = await deps.fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${deps.model}:generateContent`,
        {
          method: "POST",
          headers: { "Content-Type": "application/json", "x-goog-api-key": deps.apiKey },
          body: JSON.stringify({
            contents: [{ parts }],
            generationConfig: { temperature: 0, response_mime_type: "application/json" },
          }),
        },
      );
    } catch {
      return error(502, "upstream_unreachable");
    }

    if (upstream.status === 429) return error(429, "upstream_quota");
    if (!upstream.ok) {
      // The upstream body can echo request details, so only the status is logged.
      console.error(`Gemini responded with ${upstream.status}`);
      return error(502, "upstream_error");
    }
    return new Response(await upstream.text(), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  };
}
