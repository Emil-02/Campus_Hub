import { assertEquals } from "@std/assert";

import { createHandler, type Deps, MAX_IMAGE_BYTES, MAX_PROMPT_CHARS, parseBody } from "./handler.ts";

const geminiOk = JSON.stringify({ candidates: [{ content: { parts: [{ text: '{"ok":true}' }] } }] });

function deps(overrides: Partial<Deps> = {}): Deps & { calls: { url: string; init: RequestInit }[]; quota: string[] } {
  const calls: { url: string; init: RequestInit }[] = [];
  const quota: string[] = [];
  return {
    apiKey: "server-key",
    model: "gemini-test",
    dailyLimit: 5,
    getUserId: (token) => Promise.resolve(token === "good" ? "user-1" : null),
    consumeQuota: (userId) => {
      quota.push(userId);
      return Promise.resolve(true);
    },
    fetch: ((url: string, init: RequestInit) => {
      calls.push({ url, init });
      return Promise.resolve(new Response(geminiOk, { status: 200 }));
    }) as typeof fetch,
    calls,
    quota,
    ...overrides,
  };
}

function post(body: unknown, token: string | null = "good"): Request {
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (token !== null) headers.Authorization = `Bearer ${token}`;
  return new Request("http://localhost/gemini", {
    method: "POST",
    headers,
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

async function errorCode(res: Response): Promise<string> {
  return ((await res.json()) as { error: string }).error;
}

Deno.test("forwards the prompt and image with the server key and returns Gemini's body", async () => {
  const d = deps();
  const res = await createHandler(d)(post({ prompt: "Baca KRS", image: "AAAA", mimeType: "image/png" }));
  assertEquals(res.status, 200);
  assertEquals(await res.text(), geminiOk);
  assertEquals(d.quota, ["user-1"]);
  assertEquals(d.calls.length, 1);
  assertEquals(d.calls[0].url, "https://generativelanguage.googleapis.com/v1beta/models/gemini-test:generateContent");
  assertEquals((d.calls[0].init.headers as Record<string, string>)["x-goog-api-key"], "server-key");
  const sent = JSON.parse(d.calls[0].init.body as string);
  assertEquals(sent.contents[0].parts, [
    { text: "Baca KRS" },
    { inline_data: { mime_type: "image/png", data: "AAAA" } },
  ]);
  assertEquals(sent.generationConfig, { temperature: 0, response_mime_type: "application/json" });
});

Deno.test("sends text-only prompts without an image part", async () => {
  const d = deps();
  await createHandler(d)(post({ prompt: "Pesan dosen" }));
  assertEquals(JSON.parse(d.calls[0].init.body as string).contents[0].parts, [{ text: "Pesan dosen" }]);
});

Deno.test("rejects missing or invalid access tokens before doing anything else", async () => {
  for (const token of [null, "bad"]) {
    const d = deps();
    const res = await createHandler(d)(post({ prompt: "x" }, token));
    assertEquals(res.status, 401);
    assertEquals(await errorCode(res), "unauthorized");
    assertEquals(d.calls.length, 0);
    assertEquals(d.quota.length, 0);
  }
});

Deno.test("reports an unavailable auth service as 503", async () => {
  const d = deps({ getUserId: () => Promise.reject(new Error("down")) });
  const res = await createHandler(d)(post({ prompt: "x" }));
  assertEquals(res.status, 503);
  assertEquals(await errorCode(res), "auth_unavailable");
});

Deno.test("returns 503 when the Gemini key is not configured", async () => {
  const d = deps({ apiKey: undefined });
  const res = await createHandler(d)(post({ prompt: "x" }));
  assertEquals(res.status, 503);
  assertEquals(await errorCode(res), "ai_not_configured");
  assertEquals(d.calls.length, 0);
});

Deno.test("enforces the daily limit", async () => {
  const d = deps({ consumeQuota: () => Promise.resolve(false) });
  const res = await createHandler(d)(post({ prompt: "x" }));
  assertEquals(res.status, 429);
  assertEquals(await errorCode(res), "daily_limit_reached");
  assertEquals(d.calls.length, 0);
});

Deno.test("reports a failing quota check as 503", async () => {
  const d = deps({ consumeQuota: () => Promise.reject(new Error("db down")) });
  const res = await createHandler(d)(post({ prompt: "x" }));
  assertEquals(res.status, 503);
  assertEquals(await errorCode(res), "quota_unavailable");
  assertEquals(d.calls.length, 0);
});

Deno.test("does not count invalid requests against the quota", async () => {
  const d = deps();
  const res = await createHandler(d)(post("{not json"));
  assertEquals(res.status, 400);
  assertEquals(await errorCode(res), "invalid_body");
  assertEquals(d.quota.length, 0);
});

Deno.test("maps upstream failures", async () => {
  for (
    const [status, expected, code] of [[429, 429, "upstream_quota"], [500, 502, "upstream_error"], [
      400,
      502,
      "upstream_error",
    ]]
  ) {
    const d = deps({
      fetch: (() => Promise.resolve(new Response("{}", { status: status as number }))) as typeof fetch,
    });
    const res = await createHandler(d)(post({ prompt: "x" }));
    assertEquals(res.status, expected);
    assertEquals(await errorCode(res), code);
  }
  const d = deps({ fetch: (() => Promise.reject(new TypeError("network"))) as typeof fetch });
  const res = await createHandler(d)(post({ prompt: "x" }));
  assertEquals(res.status, 502);
  assertEquals(await errorCode(res), "upstream_unreachable");
});

Deno.test("answers CORS preflight and rejects other methods", async () => {
  const handler = createHandler(deps());
  const preflight = await handler(new Request("http://localhost/gemini", { method: "OPTIONS" }));
  assertEquals(preflight.status, 200);
  assertEquals(preflight.headers.get("Access-Control-Allow-Origin"), "*");
  const get = await handler(new Request("http://localhost/gemini"));
  assertEquals(get.status, 405);
});

Deno.test("parseBody validates prompt, image, and type", () => {
  assertEquals(parseBody(null), "invalid_body");
  assertEquals(parseBody({}), "missing_prompt");
  assertEquals(parseBody({ prompt: "   " }), "missing_prompt");
  assertEquals(parseBody({ prompt: "a".repeat(MAX_PROMPT_CHARS + 1) }), "prompt_too_long");
  assertEquals(parseBody({ prompt: "a", image: "not base64!" }), "invalid_image");
  assertEquals(
    parseBody({ prompt: "a", image: "A".repeat(Math.ceil((MAX_IMAGE_BYTES * 4) / 3) + 8) }),
    "image_too_large",
  );
  assertEquals(parseBody({ prompt: "a", image: "AAAA", mimeType: "application/pdf" }), "unsupported_image_type");
  assertEquals(parseBody({ prompt: "a", image: "AAAA" }), { prompt: "a", image: "AAAA", mimeType: "image/jpeg" });
  assertEquals(parseBody({ prompt: "a" }), { prompt: "a", mimeType: "image/jpeg" });
});

Deno.test("an oversized image is answered with 413", async () => {
  const d = deps();
  const big = "A".repeat(Math.ceil((MAX_IMAGE_BYTES * 4) / 3) + 8);
  const res = await createHandler(d)(post({ prompt: "x", image: big }));
  assertEquals(res.status, 413);
  assertEquals(d.quota.length, 0);
});
