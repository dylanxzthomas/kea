// Offline checks of the kea-chat logic. Run with either:
//   node --test supabase/functions/kea-chat/chat_test.ts     (Node 23.6+ strips the types)
//   deno test supabase/functions/kea-chat/chat_test.ts
import { test } from "node:test";
import assert from "node:assert/strict";
import {
  cleanProfile, cleanReply, type Desk, fixed1, focus, limitReply, offline, parsedReply, payload, prepare, ProviderError,
  type Rates, RequestError, usageCost, validateRequest,
} from "./chat.ts";

const RATES: Rates = { model: "gpt-5.4-2026-03-05", inputPerMillion: 2.5, cachedInputPerMillion: 0.25, outputPerMillion: 15,
  maximumInputTokens: 100_000 };

function desk(canRun = true): Desk {
  const row = (ticker: string, company: string, label: string) => ({ ticker, company, cik: "0000000001", label, conviction: "medium",
    implied_annual_return: 0.1, required_return: 0.07, summary: `Why ${company}.`, written_on: "2026-11-26" });
  return { companies: [row("NVDA", "Nvidia", "Strong Buy"), row("AAPL", "Apple Inc.", "Hold"), row("RIVN", "Rivian", "Avoid")],
    canRun, estimateUsd: null, runs: [{ ticker: "MSFT", status: "queued" }] };
}

const user = (text: string) => ({ role: "user", text });

test("accepts the body the app sends and refuses anything else", () => {
  assert.deepEqual(validateRequest({ messages: [{ role: "assistant", text: "Hi" }, user("NVDA?")], ticker: "NVDA" }).ticker, "NVDA");
  assert.equal(validateRequest({ messages: [user("hi")], ticker: null, profile: { first_name: "X" } }).ticker, null);
  const bad = [
    null, [], {}, { messages: [] }, { messages: Array(13).fill(user("hi")) }, { messages: [user("x".repeat(4001))] },
    { messages: [{ role: "system", text: "hi" }] }, { messages: [user("hi"), { role: "assistant", text: "last" }] },
    { messages: [{ role: "user", text: "hi", extra: 1 }] }, { messages: [user("")] }, { messages: [user("hi")], ticker: "AAPL);drop" },
    { messages: [user("hi")], ticker: "aapl" }, { messages: [user("hi")], other: 1 },
  ];
  for (const body of bad) assert.throws(() => validateRequest(body), RequestError, JSON.stringify(body)?.slice(0, 60));
});

test("finds the company a question is about", () => {
  const messages = (text: string) => validateRequest({ messages: [user(text)] }).messages;
  assert.equal(focus(desk(), messages("anything"), "RIVN"), "RIVN");
  assert.equal(focus(desk(), messages("What about NVDA today?"), null), "NVDA");
  assert.equal(focus(desk(), messages("tell me about apple"), null), "AAPL");
  assert.equal(focus(desk(), messages("hello"), "MSFT"), null);
});

test("builds the model input with the user's companies first", () => {
  const { messages } = validateRequest({ messages: [user("hello")], ticker: "MSFT" });
  const profile = cleanProfile({ first_name: "Dylan", experience: "seasoned", goals: ["find_stocks", "find_stocks"],
    holdings: ["RIVN", "bad!"], watchlist: [] });
  assert.deepEqual(profile, { first_name: "Dylan", experience: "seasoned", goals: ["find_stocks"], holdings: ["RIVN"], watchlist: [] });
  const data = JSON.parse(payload(desk(), messages, "MSFT", null, profile));
  assert.deepEqual(Object.keys(data), ["KEA_DESK", "USER_PROFILE", "FOCUS_MEMO", "FOCUS_TICKER_WITHOUT_MEMO", "RUNS_IN_PROGRESS",
    "ESTIMATE", "CAN_RUN", "CONVERSATION"]);
  assert.equal(data.KEA_DESK[0].ticker, "RIVN");
  assert.equal(data.KEA_DESK[0].implied_return, "10.0%");
  assert.equal(data.FOCUS_TICKER_WITHOUT_MEMO, "MSFT");
  assert.deepEqual(data.RUNS_IN_PROGRESS, [{ ticker: "MSFT", status: "queued" }]);
  assert.equal(data.ESTIMATE, "a few dollars");
  assert.equal(fixed1(3.25), "3.2"); // Python rounds exact ties to even
});

test("sends the server's Responses request and bounds its cost", () => {
  const { body, bound } = prepare('{"KEA_DESK":[]}', RATES, "low");
  const request = JSON.parse(body);
  assert.equal(request.model, RATES.model);
  assert.equal(request.text.format.strict, true);
  assert.equal(request.text.format.name, "kea_analyst_reply");
  assert.equal(request.max_output_tokens, 2500);
  assert.deepEqual(request.reasoning, { effort: "low" });
  assert.equal(request.store, false);
  assert.ok(bound > 0 && bound <= 0.2);
  assert.throws(() => prepare("x".repeat(60_000), RATES, null), ProviderError);
});

test("costs a reply from verified usage only", () => {
  const response = { model: RATES.model, service_tier: "default", usage: { input_tokens: 9000, input_tokens_details: { cached_tokens: 2000 },
    output_tokens: 700, output_tokens_details: { reasoning_tokens: 100 }, total_tokens: 9700 } };
  assert.equal(usageCost(response, RATES), 0.0285);
  assert.throws(() => usageCost({ ...response, model: "other" }, RATES), ProviderError);
  assert.throws(() => usageCost({ ...response, usage: { ...response.usage, total_tokens: 1 } }, RATES), ProviderError);
});

test("keeps only actions the desk allows", () => {
  const response = { status: "completed", output: [{ type: "message", content: [{ type: "output_text", text: JSON.stringify({
    text: "I rate Nvidia a Strong Buy.", suggestions: [" Why? ", "", "a", "b", "c"],
    actions: [{ kind: "open_memo", ticker: "NVDA", label: "" }, { kind: "open_memo", ticker: "ZZZ", label: "x" },
      { kind: "run_analysis", ticker: "MSFT", label: "Analyze MSFT" }, { kind: "delete", ticker: "NVDA", label: "x" }],
  }) }] }] };
  const reply = cleanReply(parsedReply(response), desk(false));
  assert.deepEqual(reply.actions, [{ kind: "open_memo", ticker: "NVDA", cik: "0000000001", label: "Open NVDA analysis" }]);
  assert.deepEqual(reply.suggestions, ["Why?", "a", "b"]);
  assert.equal(cleanReply(parsedReply(response), desk(true)).actions.length, 2);
  assert.deepEqual(parsedReply({ status: "incomplete" }), {});
});

test("answers offline from the desk, and limits in Kea's words", () => {
  const { messages } = validateRequest({ messages: [user("hello")] });
  const reply = offline(desk(), messages, null);
  assert.match(reply.text, /offline for conversation/);
  assert.equal(reply.actions.length, 3);
  assert.equal(offline(desk(), messages, "AAPL").actions[0].ticker, "AAPL");
  for (const reason of ["per_minute", "per_day", "daily_budget"]) {
    const limited = limitReply(reason);
    assert.ok(limited.text.length > 20);
    assert.deepEqual(limited.actions, []);
  }
});
