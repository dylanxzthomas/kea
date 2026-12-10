// kea-chat: talk with Kea, served from Supabase (December 9, 2026 launch: nobody connects to the Mac).
//
// POST, signed-in users only, with the body the app already sends to /owner/v1/analyst-chat:
//   {"messages": [{"role": "user" | "assistant", "text": str}], "ticker": str | null}
// and the same answer: {"status": "online" | "offline", "reply": {"text", "actions", "suggestions"}}.
// A chat limit answers 429 with {"status": "limited", "reply": {...}} so the app shows it as Kea's words.
//
// Every call takes a slot from `take_chat_slot` first (per-minute, per-day and a daily spend cap for
// all members), then records its cost with `record_chat_cost`. When the model can't answer, the
// templated offline reply from the desk keeps the conversation going, as on the private server.
//
// Secrets (set with `npx supabase secrets set`, never in git): OPENAI_API_KEY.
// Optional: KEA_CHAT_MODEL (default below), KEA_CHAT_REASONING_EFFORT (none | low | medium, default low),
// KEA_CHAT_INPUT_PER_MILLION / KEA_CHAT_CACHED_INPUT_PER_MILLION / KEA_CHAT_OUTPUT_PER_MILLION /
// KEA_CHAT_MAX_INPUT_TOKENS (required for any model other than the default), KEA_CHAT_ALLOWED_ORIGINS
// (comma-separated web origins; unset allows any origin, since the call carries a bearer token, not cookies).
// SUPABASE_URL, SUPABASE_ANON_KEY and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.
//
// Nothing here logs message text, profiles, tokens or keys.
//
// Design: docs/design/supabase-and-launch-serving.md (serving), docs/design/analyst.md (chat)

import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.45.4";
import {
  cleanProfile, cleanReply, type Desk, focus, isObject, LIMITS, limitReply, MAX_BODY_BYTES, MAX_RESPONSE_BYTES, offline,
  parsedReply, payload, prepare, type Rates, type Reply, RequestError, usageCost, validateRequest, validTicker,
} from "./chat.ts";

// The private server's chat model and its verified rates (runtime manifest `questions`, Dec 2026).
const DEFAULT_MODEL = "gpt-5.4-2026-03-05";
const DEFAULT_RATES = { inputPerMillion: 2.5, cachedInputPerMillion: 0.25, outputPerMillion: 15, maximumInputTokens: 100_000 };
const DEFAULT_REASONING_EFFORT = "low";
const OPENAI_ENDPOINT = "https://api.openai.com/v1/responses";
const JWT = /^Bearer ([A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+)$/;

function env(name: string): string | undefined {
  const value = Deno.env.get(name);
  return value === undefined || value.trim() === "" ? undefined : value.trim();
}

function chatRates(): Rates | null {
  const model = env("KEA_CHAT_MODEL") ?? DEFAULT_MODEL;
  if (!/^[A-Za-z0-9][A-Za-z0-9._:-]{0,99}$/.test(model)) return null;
  const defaults = model === DEFAULT_MODEL ? DEFAULT_RATES : null;
  const number = (name: string, fallback: number | undefined, maximum: number) => {
    const raw = env(name);
    if (raw === undefined) return fallback ?? null;
    const value = Number(raw);
    return Number.isFinite(value) && value >= 0 && value <= maximum ? value : null;
  };
  const inputPerMillion = number("KEA_CHAT_INPUT_PER_MILLION", defaults?.inputPerMillion, 100_000);
  const cachedInputPerMillion = number("KEA_CHAT_CACHED_INPUT_PER_MILLION", defaults?.cachedInputPerMillion, 100_000);
  const outputPerMillion = number("KEA_CHAT_OUTPUT_PER_MILLION", defaults?.outputPerMillion, 100_000);
  const maximumInputTokens = number("KEA_CHAT_MAX_INPUT_TOKENS", defaults?.maximumInputTokens, 1_000_000);
  // No verified rates, no model call: the reply is the offline one rather than an unbounded spend.
  if (inputPerMillion === null || cachedInputPerMillion === null || outputPerMillion === null || maximumInputTokens === null
    || !Number.isInteger(maximumInputTokens) || maximumInputTokens < 1) return null;
  return { model, inputPerMillion, cachedInputPerMillion, outputPerMillion, maximumInputTokens };
}

function reasoningEffort(): string | undefined {
  const value = env("KEA_CHAT_REASONING_EFFORT") ?? DEFAULT_REASONING_EFFORT;
  return ["none", "low", "medium"].includes(value) ? value : undefined;
}

function corsHeaders(req: Request): Record<string, string> {
  const allowed = (env("KEA_CHAT_ALLOWED_ORIGINS") ?? "").split(",").map((o) => o.trim()).filter(Boolean);
  const origin = req.headers.get("Origin");
  return {
    "Access-Control-Allow-Origin": allowed.length === 0 ? "*" : (origin && allowed.includes(origin) ? origin : allowed[0]),
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Access-Control-Max-Age": "86400",
    "Vary": "Origin",
  };
}

function answer(status: number, body: unknown, cors: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

/** Reads at most `limit` bytes of a stream as UTF-8, or null when it's larger or not text. */
async function readLimited(stream: ReadableStream<Uint8Array> | null, limit: number): Promise<string | null> {
  if (stream === null) return "";
  const reader = stream.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel().catch(() => {});
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// Reads (service role, filtered by the verified user id where they are per-user)
// ---------------------------------------------------------------------------

/**
 * The desk from Supabase: up to 200 kea_calls rows in desk order, kea_desk 'meta' for whether a run
 * can start, and up to 25 queued/running analysis requests. Throws only if kea_calls can't be read.
 */
async function readDesk(admin: SupabaseClient): Promise<Desk> {
  const [calls, meta, queue] = await Promise.all([
    admin.from("kea_calls").select("ticker,call").order("position", { ascending: true }).limit(200),
    admin.from("kea_desk").select("value").eq("key", "meta").maybeSingle(),
    admin.from("analysis_requests").select("ticker,status").in("status", ["queued", "running"])
      .order("created_at", { ascending: true }).limit(25),
  ]);
  if (calls.error) throw new Error("calls");
  const companies = (calls.data ?? [])
    .map((row: { ticker: unknown; call: unknown }) => row.call)
    .filter((call: unknown) => isObject(call) && validTicker(call.ticker)) as Desk["companies"];
  const value = meta.error ? null : meta.data?.value;
  const runs = new Map<string, string>();
  for (const row of queue.error ? [] : queue.data ?? []) {
    if (validTicker(row.ticker) && !runs.has(row.ticker)) runs.set(row.ticker, row.status);
  }
  return {
    companies,
    // Only whether a run can start reaches Supabase (never dollar amounts), so the estimate stays generic.
    // A missing meta row reads as open, as in the app; the queue itself enforces the limits.
    canRun: !(isObject(value) && value.budget_can_run === false),
    estimateUsd: null,
    runs: [...runs].map(([ticker, status]) => ({ ticker, status })),
  };
}

/** The published memo for `ticker` from kea_memos, or null if missing or unreadable. */
async function readMemo(admin: SupabaseClient, ticker: string): Promise<{ [key: string]: unknown } | null> {
  const { data, error } = await admin.from("kea_memos").select("memo").eq("ticker", ticker).maybeSingle();
  return !error && isObject(data?.memo) ? data.memo : null;
}

/** The user's cleaned chat profile (name, investor answers, 25 newest watchlist tickers), or null on any read error. */
async function readProfile(admin: SupabaseClient, userId: string) {
  try {
    const [people, investor, items] = await Promise.all([
      admin.from("profiles").select("first_name").eq("id", userId).maybeSingle(),
      admin.from("investor_profiles").select("experience,goals,horizon,risk_comfort,holdings").eq("user_id", userId).maybeSingle(),
      admin.from("watchlist_items").select("ticker").eq("user_id", userId).order("added_at", { ascending: false }).limit(25),
    ]);
    if (people.error || investor.error || items.error) return null;
    const raw: { [key: string]: unknown } = {};
    if (people.data) raw.first_name = people.data.first_name;
    if (investor.data) Object.assign(raw, investor.data);
    raw.watchlist = (items.data ?? []).map((row: { ticker: unknown }) => row.ticker);
    return cleanProfile(raw);
  } catch {
    return null;
  }
}

// ---------------------------------------------------------------------------
// The model call
// ---------------------------------------------------------------------------

type ModelResult = { reply: { [key: string]: unknown }; cost: number; ok: boolean };

/**
 * One bounded OpenAI Responses call. `cost` is what to record: the prepared cost bound until the
 * provider's usage is read, zero for a 4xx refusal (except 408) or a call refused before sending.
 * `ok` is false on any failure or after LIMITS.deadlineMs, and the caller then answers offline.
 */
async function askModel(input: string, apiKey: string, rates: Rates, effort: string | null): Promise<ModelResult> {
  let prepared: { body: string; bound: number };
  try {
    prepared = prepare(input, rates, effort);
  } catch {
    return { reply: {}, cost: 0, ok: false }; // refused before sending: nothing spent
  }
  // Until the provider's usage is verified, the call is counted at its cost bound, as the server's ledger does.
  let cost = prepared.bound;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), LIMITS.deadlineMs);
  const started = Date.now();
  try {
    const response = await fetch(OPENAI_ENDPOINT, {
      method: "POST",
      headers: { "Authorization": `Bearer ${apiKey}`, "Content-Type": "application/json", "Accept": "application/json" },
      body: prepared.body,
      signal: controller.signal,
      redirect: "error",
    });
    if (response.status !== 200) {
      // A refused request (bad request, auth, rate limit) isn't billed; a server error or timeout might be.
      if (response.status >= 400 && response.status < 500 && response.status !== 408) cost = 0;
      await response.body?.cancel().catch(() => {});
      return { reply: {}, cost, ok: false };
    }
    const text = await readLimited(response.body, MAX_RESPONSE_BYTES);
    if (text === null) return { reply: {}, cost, ok: false };
    const data = JSON.parse(text);
    if (!isObject(data)) return { reply: {}, cost, ok: false };
    cost = usageCost(data, rates);
    if (Date.now() - started > LIMITS.deadlineMs) return { reply: {}, cost, ok: false };
    return { reply: parsedReply(data), cost, ok: true };
  } catch {
    return { reply: {}, cost, ok: false };
  } finally {
    clearTimeout(timer);
  }
}

// ---------------------------------------------------------------------------
// The handler
// ---------------------------------------------------------------------------

Deno.serve(async (req: Request) => {
  const cors = corsHeaders(req);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return answer(405, { error: "Use POST." }, cors);

  const supabaseUrl = env("SUPABASE_URL");
  const anonKey = env("SUPABASE_ANON_KEY");
  const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceKey) return answer(503, { error: "Kea can't talk right now." }, cors);

  // 1. A signed-in user (the anon key is a JWT too, but it has no user, so getUser refuses it).
  const authorization = req.headers.get("Authorization") ?? "";
  const bearer = JWT.exec(authorization);
  if (!bearer) return answer(401, { error: "Sign in to talk with Kea." }, cors);
  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const { data: auth, error: authError } = await userClient.auth.getUser(bearer[1]);
  const user = auth?.user;
  if (authError || !user || typeof user.id !== "string") return answer(401, { error: "Sign in to talk with Kea." }, cors);

  // 2. A valid body, before any allowance is spent.
  const declared = Number(req.headers.get("Content-Length") ?? "0");
  if (!Number.isFinite(declared) || declared > MAX_BODY_BYTES) return answer(400, { error: "The request is too large." }, cors);
  const raw = await readLimited(req.body, MAX_BODY_BYTES);
  if (raw === null) return answer(400, { error: "The request is too large or not text." }, cors);
  let request: ReturnType<typeof validateRequest>;
  try {
    request = validateRequest(JSON.parse(raw));
  } catch (error) {
    return answer(400, { error: error instanceof RequestError ? error.message : "Send JSON." }, cors);
  }

  // 3. A slot from the allowance (per minute, per day, and the daily spend cap for all members).
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  const slot = await admin.rpc("take_chat_slot", { p_user: user.id });
  if (slot.error) {
    console.error("kea-chat: take_chat_slot failed");
    return answer(503, { error: "Kea can't talk right now." }, cors);
  }
  if (slot.data !== "ok") {
    return answer(429, { status: "limited", reply: limitReply(String(slot.data)) }, cors);
  }

  // 4. What Kea knows: the published desk, the focused memo, and this user's profile and watchlist.
  let desk: Desk;
  try {
    desk = await readDesk(admin);
  } catch {
    console.error("kea-chat: desk read failed");
    return answer(503, { error: "Kea can't talk right now." }, cors);
  }
  const { messages, ticker } = request;
  const symbol = focus(desk, messages, ticker);
  const [memo, profile] = await Promise.all([symbol ? readMemo(admin, symbol) : Promise.resolve(null), readProfile(admin, user.id)]);
  const input = payload(desk, messages, ticker, memo, profile);
  const fallback = (): Response => answer(200, { status: "offline", reply: offline(desk, messages, ticker) }, cors);

  // 5. The model, or the offline reply.
  const apiKey = env("OPENAI_API_KEY");
  const rates = chatRates();
  const effort = reasoningEffort();
  if (!apiKey || !rates || effort === undefined) return fallback();
  const result = await askModel(input, apiKey, rates, effort);
  if (result.cost > 0) {
    // numeric(10, 4): round up so the recorded spend never understates the call.
    const recorded = await admin.rpc("record_chat_cost", { p_user: user.id, p_cost: Math.ceil(result.cost * 10_000) / 10_000 });
    if (recorded.error) console.error("kea-chat: record_chat_cost failed");
  }
  if (!result.ok) {
    console.error("kea-chat: model reply unavailable");
    return fallback();
  }
  const reply: Reply = cleanReply(result.reply, desk);
  if (!reply.text) return fallback();
  return answer(200, { status: "online", reply }, cors);
});
