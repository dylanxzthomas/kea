// Kea, the analyst you talk to: a port of backend/analyst/chat.py for the kea-chat Edge Function.
//
// Pure logic only (no Deno or network APIs), so it can be tested with `node --test` or `deno test`.
// The instructions, reply schema, model input, reply cleaning and the offline reply match the
// private server's chat; only where the desk comes from has changed (Supabase rows, not files).
//
// Design: docs/design/analyst.md

export const MAX_MESSAGES = 12;
export const MAX_MESSAGE_CHARS = 4000;
export const MAX_BODY_BYTES = 64 * 1024;
export const MAX_REPLY_WORDS = 250;
export const ACTION_KINDS = ["open_memo", "run_analysis"] as const;
const TICKER = /^[A-Z][A-Z0-9.\-]{0,9}$/;
const WORD = /\b[A-Z]{1,5}\b/g;

export const INSTRUCTIONS = `You are Kea, the user's own investment analyst inside the Kea app. You talk like a trusted, experienced advisor who knows them: warm, plain-spoken, a little personality, confident but honest about what you don't know. You explain the why in everyday words, in short paragraphs (two to four), never a wall of text and never more than about 200 words. No bullet-point dumps unless the user asks for a list.

What you know comes only from KEA_DESK and FOCUS_MEMO in the input: Kea's published analyses, each with a call (Strong Buy, Buy, Hold, Avoid, Strong Avoid), a conviction level, the yearly return today's price offers (implied return) against the return the stock should earn for its risk (required return), the reasons, risks and what would change the view. Never invent a figure, price, date, event or source. If something isn't in what you were given, say you haven't looked into it yet.

Speak in the first person: the calls are yours ("I rate Nvidia a Strong Buy because...", "my bear case"), never "Kea rates" or "Kea sees". They are your analysis, not personal instructions; you don't know their full finances, so for decisions about their own money you can say what Kea's analysis implies and what you would watch, without telling them what to do with their savings. No hype, no guarantees.

When a company has a published memo, you may add an open_memo action for it. If they ask about a company with no memo, or ask you to analyze one, offer to run a full analysis and add a run_analysis action for its ticker; say it reads the company's filings, earnings calls and recent news and joins Kea's reading list; it's free for them, one new company a day, and usually ready within a few hours. Never mention a dollar cost or a budget. If CAN_RUN is false, say Kea's reading list is full right now and to ask again later. End with up to three short follow-up suggestions the user might tap, phrased as the user would say them.

USER_PROFILE, when present, is what this person told Kea about themselves. Use it to tailor how you talk, never what the calls are: the calls and their figures are the same for everyone. Use their first name now and then, not in every reply. Lead with what matters for their goals (finding stocks, understanding what they own, knowing when to buy or sell, or learning how to analyze). If experience is "just_starting", explain any term you use in plain words and teach one idea at a time; if "seasoned", be brief and technical. Bring up their HOLDINGS and WATCHLIST companies first when they are on the desk, and offer to analyze ones that aren't. Frame what you'd watch for their horizon ("months", "few_years" or "five_plus") and risk comfort (what they'd do after a 20% drop: "sell", "wait" or "buy_more"), without telling them what to buy or sell.`;

/** JSON schema for the model's structured reply: text, up to the allowed action kinds, and suggestions. */
export function replySchema(): Record<string, unknown> {
  return {
    type: "object", additionalProperties: false, required: ["text", "actions", "suggestions"],
    properties: {
      text: { type: "string" },
      actions: {
        type: "array", items: {
          type: "object", additionalProperties: false, required: ["kind", "ticker", "label"],
          properties: { kind: { type: "string", enum: [...ACTION_KINDS] }, ticker: { type: "string" }, label: { type: "string" } },
        },
      },
      suggestions: { type: "array", items: { type: "string" } },
    },
  };
}

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

export type Json = null | boolean | number | string | Json[] | { [key: string]: Json };
export type Turn = { role: "user" | "assistant"; text: string };
export type Company = { [key: string]: Json };
export type Desk = {
  companies: Company[];
  canRun: boolean;
  estimateUsd: number | null;
  runs: { ticker: string; status: string }[];
};
export type Profile = { [key: string]: Json };
export type Action = { kind: string; ticker: string; cik: string | null; label: string };
export type Reply = { text: string; actions: Action[]; suggestions: string[] };
export type Envelope = { status: "online" | "offline" | "limited"; reply: Reply };

/** A request the app should fix; index.ts answers it with a 400 and this message. */
export class RequestError extends Error {}

// ---------------------------------------------------------------------------
// Request validation: the body the app already sends to /owner/v1/analyst-chat
// ---------------------------------------------------------------------------

/**
 * Checks the chat body: 1 to MAX_MESSAGES user/assistant turns of 1 to MAX_MESSAGE_CHARS characters,
 * the last from the user, and an optional ticker. A `profile` key is accepted but ignored (the
 * signed-in user's stored profile is used instead). Throws RequestError otherwise.
 */
export function validateRequest(body: unknown): { messages: Turn[]; ticker: string | null } {
  if (!isObject(body) || !Object.keys(body).every((k) => k === "messages" || k === "ticker" || k === "profile") || !("messages" in body)) {
    throw new RequestError("Send messages and an optional ticker.");
  }
  const messages = body.messages;
  if (!Array.isArray(messages) || messages.length < 1 || messages.length > MAX_MESSAGES) {
    throw new RequestError(`Send between one and ${MAX_MESSAGES} messages.`);
  }
  const clean: Turn[] = [];
  for (const message of messages) {
    if (!isObject(message) || Object.keys(message).length !== 2 || !("role" in message) || !("text" in message)
      || (message.role !== "user" && message.role !== "assistant") || typeof message.text !== "string"
      || message.text.length < 1 || message.text.length > MAX_MESSAGE_CHARS) {
      throw new RequestError("Each message needs a user or assistant role and text.");
    }
    clean.push({ role: message.role, text: message.text });
  }
  if (clean[clean.length - 1].role !== "user") throw new RequestError("The last message must be the user's.");
  const ticker = body.ticker ?? null;
  if (ticker !== null && (typeof ticker !== "string" || !TICKER.test(ticker))) throw new RequestError("Invalid ticker.");
  // A profile in the body is ignored: the signed-in user's own profile is read on the server, as before.
  return { messages: clean, ticker };
}

/** True for an uppercase ticker of 1-10 characters (letters, digits, '.', '-') starting with a letter. */
export function validTicker(value: unknown): value is string {
  return typeof value === "string" && TICKER.test(value);
}

// ---------------------------------------------------------------------------
// Profile (rows read from Supabase; bad fields are dropped, as clean_profile(strict=False))
// ---------------------------------------------------------------------------

const PROFILE_VALUES: Record<string, string[]> = {
  experience: ["just_starting", "few_years", "seasoned"],
  goals: ["find_stocks", "understand_holdings", "buy_sell_timing", "learn_analysis"],
  horizon: ["months", "few_years", "five_plus"],
  risk_comfort: ["sell", "wait", "buy_more"],
};
const NAME = /^[\p{L}\p{M}]+(?:[ '.\-][\p{L}\p{M}]+)*$/u;

/**
 * Keeps only the known profile fields with allowed values (first name, experience, goals, horizon,
 * risk comfort, up to 25 unique holdings and watchlist tickers); bad fields are dropped, not fatal.
 * Returns null when nothing usable is left.
 */
export function cleanProfile(raw: { [key: string]: unknown }): Profile | null {
  const clean: Profile = {};
  const name = raw.first_name;
  if (typeof name === "string" && name.trim().length >= 1 && name.trim().length <= 40 && NAME.test(name.trim())) {
    clean.first_name = name.trim();
  }
  for (const key of ["experience", "horizon", "risk_comfort"]) {
    const value = raw[key];
    if (typeof value === "string" && PROFILE_VALUES[key].includes(value)) clean[key] = value;
  }
  const goals = raw.goals;
  if (Array.isArray(goals) && goals.length <= 4 && goals.every((g) => typeof g === "string" && PROFILE_VALUES.goals.includes(g))) {
    clean.goals = [...new Set(goals as string[])];
  }
  for (const key of ["holdings", "watchlist"]) {
    const tickers = raw[key];
    if (tickers === null || tickers === undefined) continue;
    clean[key] = Array.isArray(tickers) ? [...new Set(tickers.filter(validTicker))].slice(0, 25) : [];
  }
  return Object.keys(clean).length ? clean : null;
}

// ---------------------------------------------------------------------------
// Model input
// ---------------------------------------------------------------------------

/** A fraction as a percentage with one decimal (0.123 -> "12.3%"), or null if not a finite number. */
export function pct(value: unknown): string | null {
  return typeof value === "number" && Number.isFinite(value) ? `${fixed1(value * 100)}%` : null;
}

/** One decimal place, rounding exact ties to even as Python's format does (toFixed rounds them up). */
export function fixed1(value: number): string {
  const [whole, fraction] = value.toFixed(60).split(".");
  if (/^[0-9]50*$/.test(fraction) && Number(fraction[0]) % 2 === 0) return `${whole}.${fraction[0]}`;
  return value.toFixed(1);
}

function get(object: unknown, key: string): Json {
  return isObject(object) && key in object ? (object[key] as Json) : null;
}

function list(value: unknown): unknown[] {
  return Array.isArray(value) ? value : [];
}

/** What the model may say about one company: the published memo's reader-facing parts, no source quotes. */
export function memoDigest(memo: { [key: string]: unknown }): { [key: string]: Json } {
  const texts = (items: unknown) => list(items).slice(0, 5).map((r) => get(r, "text"));
  return {
    ticker: get(memo, "ticker"), company: get(memo, "company"), written_on: get(memo, "written_on"),
    share_price: get(memo, "share_price"), price_date: get(memo, "price_date"),
    call: get(memo, "label"), conviction: get(memo, "conviction"),
    why_conviction_is_not_higher: get(memo, "conviction_failed_checks"),
    implied_return: pct(memo.implied_annual_return), required_return: pct(memo.required_return),
    buy_below: get(memo, "buy_below"), priced_about_right_at: get(memo, "priced_about_right_at"), avoid_above: get(memo, "avoid_above"),
    summary: get(memo, "summary"), thesis: get(memo, "thesis"), business: get(memo, "business"),
    what_the_price_assumes: get(memo, "what_the_price_assumes"),
    reasons: texts(memo.reasons),
    risks: texts(memo.risks),
    what_would_change_the_view: list(memo.change_conditions).slice(0, 5).map((c) => ({
      condition: get(c, "condition"), threshold: get(c, "threshold"), check_by: get(c, "check_by"),
    })),
    cases: list(memo.cases).map((c) => ({
      name: get(c, "name"), weight: get(c, "weight"), earnings_growth: pct(get(c, "earnings_growth")),
      implied_return: pct(get(c, "implied_return")),
    })),
    drivers: list(memo.drivers).slice(0, 6).map((d) => ({ name: get(d, "name"), latest: get(d, "latest"), direction: get(d, "direction") })),
    competitors: get(memo.competitors, "text"),
    versus_consensus: get(memo.consensus, "how"),
    runs_agree: get(memo, "runs_agree"), runs_disagreement: get(memo, "runs_disagreement"),
  };
}

/** The company the conversation is about: the app's focus, a ticker in the last message, or a name in it. */
export function focus(desk: Desk, messages: Turn[], ticker: string | null): string | null {
  const tickers = new Set(desk.companies.map((c) => c.ticker as string));
  const names = new Map<string, string>();
  for (const c of desk.companies) {
    if (typeof c.company === "string" && c.company) names.set(c.company.toLowerCase(), c.ticker as string);
  }
  if (ticker !== null && tickers.has(ticker)) return ticker;
  const last = messages[messages.length - 1].text;
  for (const word of last.match(WORD) ?? []) {
    if (tickers.has(word)) return word;
  }
  const lowered = last.toLowerCase();
  for (const [name, symbol] of names) {
    const first = name.trim().split(/\s+/)[0];
    if (first && lowered.includes(first)) return symbol;
  }
  return null;
}

/**
 * The model input as one JSON string: the desk (the user's holdings and watchlist first), the
 * profile, the focus memo digest, runs in progress, whether a run can start, and the conversation.
 */
export function payload(desk: Desk, messages: Turn[], ticker: string | null, focusMemo: { [key: string]: unknown } | null,
  profile: Profile | null): string {
  let companies = desk.companies;
  if (profile) {
    // The user's own companies first, so the reply starts where their attention is.
    const mine = new Set([...(profile.holdings as string[] ?? []), ...(profile.watchlist as string[] ?? [])]);
    companies = [...companies].sort((a, b) => Number(!mine.has(a.ticker as string)) - Number(!mine.has(b.ticker as string)));
  }
  const data = {
    KEA_DESK: companies.map((c) => ({
      ticker: c.ticker ?? null, company: c.company ?? null, call: c.label ?? null, conviction: c.conviction ?? null,
      implied_return: pct(c.implied_annual_return), required_return: pct(c.required_return),
      summary: c.summary ?? null, written_on: c.written_on ?? null,
    })),
    USER_PROFILE: profile,
    FOCUS_MEMO: focusMemo ? memoDigest(focusMemo) : null,
    FOCUS_TICKER_WITHOUT_MEMO: ticker && !focusMemo ? ticker : null,
    RUNS_IN_PROGRESS: desk.runs.filter((r) => r.status !== "published" && r.status !== "failed").map((r) => ({ ticker: r.ticker, status: r.status })),
    ESTIMATE: desk.estimateUsd ? `$${desk.estimateUsd.toFixed(0)}` : "a few dollars",
    CAN_RUN: desk.canRun,
    CONVERSATION: messages,
  };
  return JSON.stringify(data);
}

// ---------------------------------------------------------------------------
// The model request and its cost (the same Responses API body as OpenAIAnalystChatProvider)
// ---------------------------------------------------------------------------

export type Rates = {
  model: string;
  inputPerMillion: number;
  cachedInputPerMillion: number;
  outputPerMillion: number;
  maximumInputTokens: number;
};
export type Limits = { maximumCostUsd: number; deadlineMs: number; maximumOutputTokens: number; maximumInputCharacters: number };
export const LIMITS: Limits = { maximumCostUsd: 0.20, deadlineMs: 45_000, maximumOutputTokens: 2500, maximumInputCharacters: 60_000 };
export const MAX_RESPONSE_BYTES = 128_000;

/** The model call failed or returned something unusable; the caller falls back to the offline reply. */
export class ProviderError extends Error {}

/** The request body, and the most the call can cost (refused above the cost bound, as the server does). */
export function prepare(input: string, rates: Rates, reasoningEffort: string | null, limits: Limits = LIMITS): { body: string; bound: number } {
  if (input.length + INSTRUCTIONS.length > limits.maximumInputCharacters) throw new ProviderError("too long");
  const request: { [key: string]: unknown } = {
    model: rates.model, instructions: INSTRUCTIONS, input,
    text: { format: { type: "json_schema", name: "kea_analyst_reply", strict: true, schema: replySchema() } },
    max_output_tokens: limits.maximumOutputTokens, store: false, stream: false, background: false,
    tools: [], tool_choice: "none", truncation: "disabled", service_tier: "default",
  };
  if (reasoningEffort !== null) request.reasoning = { effort: reasoningEffort };
  const body = JSON.stringify(request);
  const tokenBound = new TextEncoder().encode(body).length + 8192;
  const bound = (tokenBound * Math.max(rates.inputPerMillion, rates.cachedInputPerMillion)
    + limits.maximumOutputTokens * rates.outputPerMillion) / 1_000_000;
  if (tokenBound > rates.maximumInputTokens || bound > limits.maximumCostUsd) throw new ProviderError("cost bound");
  return { body, bound };
}

function count(value: unknown): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < 0 || value > 1_000_000) throw new ProviderError("usage");
  return value;
}

/** Cost from the provider's usage, checked the way RateCard.usage checks it (no cache-write rates configured). */
export function usageCost(response: { [key: string]: unknown }, rates: Rates): number {
  if (response.model !== rates.model || response.service_tier !== "default") throw new ProviderError("model or tier");
  const usage = response.usage;
  if (!isObject(usage)) throw new ProviderError("usage");
  const allowed = ["input_tokens", "input_tokens_details", "output_tokens", "output_tokens_details", "total_tokens"];
  if (Object.keys(usage).some((k) => !allowed.includes(k))) throw new ProviderError("usage dimensions");
  const input = count(usage.input_tokens);
  const output = count(usage.output_tokens);
  const details = usage.input_tokens_details;
  const outDetails = usage.output_tokens_details ?? {};
  if (!isObject(details) || Object.keys(details).some((k) => !["cached_tokens", "cache_write_tokens", "cache_write_tokens_details"].includes(k))
    || !isObject(outDetails) || Object.keys(outDetails).some((k) => k !== "reasoning_tokens")) {
    throw new ProviderError("usage details");
  }
  const cached = count(details.cached_tokens);
  const written = count(details.cache_write_tokens ?? 0);
  if (written !== 0) throw new ProviderError("cache writes lack a verified rate");
  if (cached > input || input > rates.maximumInputTokens || count(outDetails.reasoning_tokens ?? 0) > output) {
    throw new ProviderError("usage coverage");
  }
  if ("total_tokens" in usage && count(usage.total_tokens) !== input + output) throw new ProviderError("totals");
  return ((input - cached) * rates.inputPerMillion + cached * rates.cachedInputPerMillion + output * rates.outputPerMillion) / 1_000_000;
}

/** The structured reply from a completed response, or {} (which becomes the offline reply). */
export function parsedReply(response: { [key: string]: unknown }): { [key: string]: unknown } {
  let parsed: { [key: string]: unknown } = {};
  if (response.status !== "completed") return parsed;
  for (const item of list(response.output)) {
    if (!isObject(item) || item.type !== "message") continue;
    for (const content of list(item.content)) {
      if (!isObject(content) || content.type !== "output_text") continue;
      try {
        const candidate = JSON.parse(typeof content.text === "string" ? content.text : "");
        if (isObject(candidate)) parsed = candidate;
      } catch {
        continue;
      }
    }
  }
  return parsed;
}

// ---------------------------------------------------------------------------
// Replies
// ---------------------------------------------------------------------------

/**
 * Makes a model reply safe to show: text cut near MAX_REPLY_WORDS, at most three actions (open_memo
 * only for desk companies, run_analysis only when a run can start, CIK filled from the desk) and at
 * most three suggestions of up to 80 characters.
 */
export function cleanReply(reply: { [key: string]: unknown }, desk: Desk): Reply {
  const tickers = new Set(desk.companies.map((c) => c.ticker as string));
  const ciks = new Map(desk.companies.map((c) => [c.ticker as string, typeof c.cik === "string" ? c.cik : null]));
  let text = typeof reply.text === "string" ? reply.text : "";
  const words = text.split(/\s+/).filter(Boolean);
  if (words.length > MAX_REPLY_WORDS + 40) text = words.slice(0, MAX_REPLY_WORDS).join(" ").replace(/[,;:]+$/, "") + "…";
  const actions: Action[] = [];
  for (const action of list(reply.actions)) {
    if (!isObject(action) || !(ACTION_KINDS as readonly unknown[]).includes(action.kind)) continue;
    const symbol = action.ticker;
    if (!validTicker(symbol)) continue;
    if (action.kind === "open_memo" && !tickers.has(symbol)) continue;
    if (action.kind === "run_analysis" && !desk.canRun) continue;
    const label = typeof action.label === "string" && action.label.trim()
      ? action.label
      : action.kind === "open_memo" ? `Open ${symbol} analysis` : `Analyze ${symbol}`;
    actions.push({ kind: action.kind as string, ticker: symbol, cik: ciks.get(symbol) ?? null, label: label.slice(0, 60) });
  }
  const suggestions = list(reply.suggestions)
    .filter((s): s is string => typeof s === "string" && s.trim().length > 0)
    .map((s) => s.trim().slice(0, 80))
    .slice(0, 3);
  return { text, actions: actions.slice(0, 3), suggestions };
}

/** The templated reply when the model can't answer: where Kea stands, from the desk. */
export function offline(desk: Desk, messages: Turn[], ticker: string | null): Reply {
  const companies = desk.companies;
  const symbol = focus(desk, messages, ticker);
  let text: string;
  let actions: Action[];
  if (symbol) {
    const memo = companies.find((c) => c.ticker === symbol)!;
    text = `I can't talk it through live right now, but here's where Kea stands on ${memo.company}. ${memo.summary ?? ""} `
      + "Open the full analysis for the reasons, the risks and what would change the view.";
    actions = [{ kind: "open_memo", ticker: symbol, cik: typeof memo.cik === "string" ? memo.cik : null, label: `Open ${symbol} analysis` }];
  } else if (companies.length) {
    const top = companies.slice(0, 3);
    const lines = top.map((c) => `${c.company} is a ${c.label} (${c.conviction} conviction).`).join(" ");
    text = `Hi. I'm offline for conversation at the moment, so here's the short version of today's desk. ${lines} `
      + "Tap any of them for the full reasoning.";
    actions = top.map((c) => ({ kind: "open_memo", ticker: c.ticker as string, cik: typeof c.cik === "string" ? c.cik : null,
      label: `Open ${c.ticker}` }));
  } else {
    text = "Hi. I don't have any published analyses yet, and I'm offline for conversation right now.";
    actions = [];
  }
  return { text, actions, suggestions: companies.slice(0, 2).map((c) => `What's the case for ${c.ticker}?`) };
}

/** What Kea says when a chat limit is reached, in the same reply shape so the app shows it as Kea's words. */
export function limitReply(reason: string): Reply {
  const text: Record<string, string> = {
    per_minute: "You're asking faster than I can think it through. Give me a minute, then ask again.",
    per_day: "That's all the questions I can take from you today. My calls and memos are still open to read, and I'll be back to talk tomorrow.",
    daily_budget: "I've reached my conversation limit for today. My calls and memos are still open to read, and I'll be talking again tomorrow.",
  };
  return { text: text[reason] ?? "I need a moment before the next question. Try again shortly.", actions: [], suggestions: [] };
}

/** True for a plain JSON object (not null, not an array). */
export function isObject(value: unknown): value is { [key: string]: unknown } {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
