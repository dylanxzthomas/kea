"""Kea, the analyst you talk to: a conversation grounded in the published desk.

Replies come from the backend's existing OpenAI provider and the private server's
existing budget ledger (the same allowance owner questions use), never from the
lab's Anthropic cap, which is kept for memo runs. Every figure in a reply must
come from the desk or the focused memo given to the model; if the provider is
not configured, the allowance is out or the call fails, a templated reply built
from the desk keeps the conversation working and says it is offline.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from dataclasses import dataclass
from decimal import Decimal, ROUND_CEILING, localcontext
import json
import re
import time
import uuid

from ..model_provider import ENDPOINT, MAX_RESPONSE_BYTES, HTTPResponse, ModelProviderError, OpenAIResearchProvider, _decode, _post

MAX_MESSAGES = 12
MAX_MESSAGE_CHARS = 4000
MAX_REPLY_WORDS = 250
ACTION_KINDS = ("open_memo", "run_analysis")
_WORD = re.compile(r"\b[A-Z]{1,5}\b")

INSTRUCTIONS = """You are Kea, the user's own investment analyst inside the Kea app. You talk like a trusted, experienced advisor who knows them: warm, plain-spoken, a little personality, confident but honest about what you don't know. You explain the why in everyday words, in short paragraphs (two to four), never a wall of text and never more than about 200 words. No bullet-point dumps unless the user asks for a list.

What you know comes only from KEA_DESK and FOCUS_MEMO in the input: Kea's published analyses, each with a call (Strong Buy, Buy, Hold, Avoid, Strong Avoid), a conviction level, the yearly return today's price offers (implied return) against the return the stock should earn for its risk (required return), the reasons, risks and what would change the view. Never invent a figure, price, date, event or source. If something isn't in what you were given, say you haven't looked into it yet.

Speak in the first person: the calls are yours ("I rate Nvidia a Strong Buy because...", "my bear case"), never "Kea rates" or "Kea sees". They are your analysis, not personal instructions; you don't know their full finances, so for decisions about their own money you can say what Kea's analysis implies and what you would watch, without telling them what to do with their savings. No hype, no guarantees.

When a company has a published memo, you may add an open_memo action for it. If they ask about a company with no memo, or ask you to analyze one, offer to run a full analysis and add a run_analysis action for its ticker; say it reads the company's filings, earnings calls and recent news, takes several minutes, and costs about ESTIMATE from the analysis budget. If CAN_RUN is false, say a new analysis can't start right now because the analysis budget is used up. End with up to three short follow-up suggestions the user might tap, phrased as the user would say them.

USER_PROFILE, when present, is what this person told Kea about themselves. Use it to tailor how you talk, never what the calls are: the calls and their figures are the same for everyone. Use their first name now and then, not in every reply. Lead with what matters for their goals (finding stocks, understanding what they own, knowing when to buy or sell, or learning how to analyze). If experience is "just_starting", explain any term you use in plain words and teach one idea at a time; if "seasoned", be brief and technical. Bring up their HOLDINGS and WATCHLIST companies first when they are on the desk, and offer to analyze ones that aren't. Frame what you'd watch for their horizon ("months", "few_years" or "five_plus") and risk comfort (what they'd do after a 20% drop: "sell", "wait" or "buy_more"), without telling them what to buy or sell."""


def reply_schema() -> dict:
    """Strict JSON schema for one reply: text, actions (an ACTION_KINDS kind, ticker and label) and suggestions."""
    return {"type": "object", "additionalProperties": False, "required": ["text", "actions", "suggestions"],
            "properties": {
                "text": {"type": "string"},
                "actions": {"type": "array", "items": {"type": "object", "additionalProperties": False,
                                                       "required": ["kind", "ticker", "label"],
                                                       "properties": {"kind": {"type": "string", "enum": list(ACTION_KINDS)},
                                                                      "ticker": {"type": "string"}, "label": {"type": "string"}}}},
                "suggestions": {"type": "array", "items": {"type": "string"}}}}


@dataclass(frozen=True)
class ChatLimits:
    """Per-reply bounds: cost reserved from the ledger, wall-clock deadline, output tokens and input size."""

    maximum_cost_usd: Decimal = Decimal("0.20")
    deadline_seconds: float = 45.0
    maximum_output_tokens: int = 2500
    maximum_input_characters: int = 60000


class OpenAIAnalystChatProvider(OpenAIResearchProvider):
    """One Responses API call with a strict JSON reply; returns {"reply": dict, "usage": dict}."""

    def prepare(self, payload: str, limits: ChatLimits) -> bytes:
        """Build the request body, refusing it (ModelProviderError) when the input is too long or a
        worst-case cost estimate (body bytes + 8192 as an input-token bound, full output budget) could
        exceed `limits.maximum_cost_usd`."""
        if len(payload) + len(INSTRUCTIONS) > limits.maximum_input_characters:
            raise ModelProviderError("The conversation is too long for one reply.")
        request = {"model": self.model, "instructions": INSTRUCTIONS, "input": payload,
                   "text": {"format": {"type": "json_schema", "name": "kea_analyst_reply", "strict": True, "schema": reply_schema()}},
                   "max_output_tokens": limits.maximum_output_tokens, "store": False, "stream": False, "background": False,
                   "tools": [], "tool_choice": "none", "truncation": "disabled", "service_tier": "default"}
        if self.reasoning_effort is not None:
            request["reasoning"] = {"effort": self.reasoning_effort}
        body = json.dumps(request, ensure_ascii=False, allow_nan=False, separators=(",", ":")).encode()
        token_bound = len(body) + 8192
        rates = (self.rates.input_per_million, self.rates.cached_input_per_million)
        with localcontext() as context:
            context.prec = 100
            context.rounding = ROUND_CEILING
            bound = (token_bound * max(rates) + limits.maximum_output_tokens * self.rates.output_per_million) / 1_000_000
        if token_bound > self.rates.maximum_input_tokens or bound > limits.maximum_cost_usd:
            raise ModelProviderError("The reply could exceed its cost bound.")
        return body

    def reply(self, payload: str, limits: ChatLimits) -> dict:
        """Send one request and return {"reply", "usage"}. `reply` is the last parseable JSON object in a
        completed response, or {} when none parses; transport or shape failures raise ModelProviderError."""
        body = self.prepare(payload, limits)
        response = (self.transport or _post)(body, self.api_key, limits.deadline_seconds, MAX_RESPONSE_BYTES)
        if not isinstance(response, HTTPResponse) or response.status != 200 or response.final_url != ENDPOINT:
            raise ModelProviderError("The model service did not return a reply.")
        data = _decode(response.body)
        if type(data) is not dict:
            raise ModelProviderError("Provider response is not an object.")
        usage = self.rates.usage(data, self.model)
        parsed = {}
        if data.get("status") == "completed":
            for item in data.get("output") or []:
                if type(item) is dict and item.get("type") == "message":
                    for content in item.get("content") or []:
                        if type(content) is dict and content.get("type") == "output_text":
                            try:
                                candidate = json.loads(content.get("text") or "")
                            except ValueError:
                                continue
                            if type(candidate) is dict:
                                parsed = candidate
        return {"reply": parsed, "usage": usage}


def _pct(value) -> str | None:
    return None if value is None else f"{value * 100:.1f}%"


def memo_digest(memo: dict) -> dict:
    """What the model may say about one company: the published memo's reader-facing parts, no source quotes."""
    return {"ticker": memo.get("ticker"), "company": memo.get("company"), "written_on": memo.get("written_on"),
            "share_price": memo.get("share_price"), "price_date": memo.get("price_date"),
            "call": memo.get("label"), "conviction": memo.get("conviction"),
            "why_conviction_is_not_higher": memo.get("conviction_failed_checks"),
            "implied_return": _pct(memo.get("implied_annual_return")), "required_return": _pct(memo.get("required_return")),
            "buy_below": memo.get("buy_below"), "priced_about_right_at": memo.get("priced_about_right_at"), "avoid_above": memo.get("avoid_above"),
            "summary": memo.get("summary"), "thesis": memo.get("thesis"), "business": memo.get("business"),
            "what_the_price_assumes": memo.get("what_the_price_assumes"),
            "reasons": [r.get("text") for r in memo.get("reasons") or []][:5],
            "risks": [r.get("text") for r in memo.get("risks") or []][:5],
            "what_would_change_the_view": [{"condition": c.get("condition"), "threshold": c.get("threshold"), "check_by": c.get("check_by")}
                                           for c in memo.get("change_conditions") or []][:5],
            "cases": [{"name": c.get("name"), "weight": c.get("weight"), "earnings_growth": _pct(c.get("earnings_growth")),
                       "implied_return": _pct(c.get("implied_return"))} for c in memo.get("cases") or []],
            "drivers": [{"name": d.get("name"), "latest": d.get("latest"), "direction": d.get("direction")} for d in memo.get("drivers") or []][:6],
            "competitors": (memo.get("competitors") or {}).get("text"),
            "versus_consensus": (memo.get("consensus") or {}).get("how"),
            "runs_agree": memo.get("runs_agree"), "runs_disagreement": memo.get("runs_disagreement")}


PROFILE_VALUES = {
    "experience": {"just_starting", "few_years", "seasoned"},
    "goals": {"find_stocks", "understand_holdings", "buy_sell_timing", "learn_analysis"},
    "horizon": {"months", "few_years", "five_plus"},
    "risk_comfort": {"sell", "wait", "buy_more"},
}
_TICKER = re.compile(r"[A-Z][A-Z0-9.\-]{0,9}")
_NAME = re.compile(r"[^\W\d_][^\W\d_ '.\-]*(?:[ '.\-][^\W\d_]+)*")


def clean_profile(raw, *, strict: bool = True) -> dict | None:
    """The investor profile Kea tailors to: first name, experience, goals, horizon, risk comfort,
    holdings and watchlist tickers (25 each at most). `strict` rejects bad fields (requests from the
    app); otherwise bad fields are dropped (rows read from Supabase)."""
    if raw is None:
        return None
    if not isinstance(raw, dict) or not set(raw) <= {"first_name", *PROFILE_VALUES, "holdings", "watchlist"}:
        raise ValueError("Unknown profile fields.")
    clean = {}

    def bad(message):
        if strict:
            raise ValueError(message)

    name = raw.get("first_name")
    if name is not None:
        if isinstance(name, str) and 1 <= len(name.strip()) <= 40 and _NAME.fullmatch(name.strip()):
            clean["first_name"] = name.strip()
        else:
            bad("Invalid first name.")
    for key in ("experience", "horizon", "risk_comfort"):
        value = raw.get(key)
        if value is None:
            continue
        if value in PROFILE_VALUES[key]:
            clean[key] = value
        else:
            bad(f"Invalid {key}.")
    goals = raw.get("goals")
    if goals is not None:
        if isinstance(goals, list) and len(goals) <= 4 and all(g in PROFILE_VALUES["goals"] for g in goals):
            clean["goals"] = list(dict.fromkeys(goals))
        else:
            bad("Invalid goals.")
    for key in ("holdings", "watchlist"):
        tickers = raw.get(key)
        if tickers is None:
            continue
        if isinstance(tickers, list) and all(isinstance(t, str) and _TICKER.fullmatch(t) for t in tickers):
            clean[key] = list(dict.fromkeys(tickers))[:25]
        elif strict:
            raise ValueError(f"Invalid {key}.")
        else:
            clean[key] = [t for t in tickers if isinstance(t, str) and _TICKER.fullmatch(t)][:25] if isinstance(tickers, list) else []
    return clean or None


def validate_request(body) -> tuple[list, str | None]:
    """validate_request_with_profile without the profile."""
    messages, ticker, _ = validate_request_with_profile(body)
    return messages, ticker


def validate_request_with_profile(body) -> tuple[list, str | None, dict | None]:
    """Check a chat request body and return (messages, ticker, profile); raises ValueError on any bad field.

    Accepts 1-50 user/assistant messages ending with the user's, but keeps only the last MAX_MESSAGES.
    """
    if not isinstance(body, dict) or not set(body) <= {"messages", "ticker", "profile"} or "messages" not in body:
        raise ValueError("Send messages, an optional ticker and an optional profile.")
    messages = body["messages"]
    if not isinstance(messages, list) or not 1 <= len(messages) <= 50:
        raise ValueError("Send between one and fifty messages.")
    clean = []
    for message in messages:
        if (not isinstance(message, dict) or set(message) != {"role", "text"} or message["role"] not in ("user", "assistant")
                or not isinstance(message["text"], str) or not 1 <= len(message["text"]) <= MAX_MESSAGE_CHARS):
            raise ValueError("Each message needs a user or assistant role and text.")
        clean.append({"role": message["role"], "text": message["text"]})
    if clean[-1]["role"] != "user":
        raise ValueError("The last message must be the user's.")
    ticker = body.get("ticker")
    if ticker is not None and (not isinstance(ticker, str) or not re.fullmatch(r"[A-Z][A-Z0-9.\-]{0,9}", ticker)):
        raise ValueError("Invalid ticker.")
    return clean[-MAX_MESSAGES:], ticker, clean_profile(body.get("profile"))


class AnalystChat:
    """`dependencies()` is a context manager yielding (provider, ledger) or None when chat is not configured."""

    def __init__(self, desk, *, dependencies=None, limits: ChatLimits = ChatLimits()):
        self.desk = desk
        self.dependencies = dependencies
        self.limits = limits

    def _focus(self, desk: dict, messages: list, ticker):
        tickers = {c["ticker"] for c in desk["companies"]}
        names = {c["company"].lower(): c["ticker"] for c in desk["companies"] if c.get("company")}
        if ticker in tickers:
            return ticker
        last = messages[-1]["text"]
        for word in _WORD.findall(last):
            if word in tickers:
                return word
        lowered = last.lower()
        for name, symbol in names.items():
            if name.split()[0] in lowered:
                return symbol
        return None

    def payload(self, messages: list, ticker, profile: dict | None = None) -> tuple[str, dict]:
        """Return (JSON model input, desk): the desk summary, the focus company's memo digest if any,
        runs in progress, the per-analysis estimate, CAN_RUN, the profile and the conversation."""
        desk = self.desk.desk()
        focus = self._focus(desk, messages, ticker)
        memo = self.desk.memo(focus) if focus else None
        budget = desk["budget"]
        estimate = budget.get("per_analysis_usd_estimate")
        companies = desk["companies"]
        if profile:
            # The user's own companies first, so the reply starts where their attention is.
            mine = set(profile.get("holdings", [])) | set(profile.get("watchlist", []))
            companies = sorted(companies, key=lambda c: c["ticker"] not in mine)
        data = {"KEA_DESK": [{"ticker": c["ticker"], "company": c["company"], "call": c["label"], "conviction": c["conviction"],
                              "implied_return": _pct(c["implied_annual_return"]), "required_return": _pct(c["required_return"]),
                              "summary": c["summary"], "written_on": c["written_on"]} for c in companies],
                "USER_PROFILE": profile,
                "FOCUS_MEMO": memo_digest(memo) if memo else None,
                "FOCUS_TICKER_WITHOUT_MEMO": ticker if ticker and memo is None else None,
                "RUNS_IN_PROGRESS": [{"ticker": r["ticker"], "status": r["status"]} for r in desk["runs"] if r["status"] not in ("published", "failed")],
                "ESTIMATE": f"${estimate:.0f}" if estimate else "a few dollars", "CAN_RUN": bool(budget.get("can_run")),
                "CONVERSATION": messages}
        return json.dumps(data, ensure_ascii=False, separators=(",", ":")), desk

    def _clean(self, reply: dict, desk: dict) -> dict:
        tickers = {c["ticker"] for c in desk["companies"]}
        ciks = {c["ticker"]: c.get("cik") for c in desk["companies"]}
        text = reply.get("text") if isinstance(reply.get("text"), str) else ""
        words = text.split()
        if len(words) > MAX_REPLY_WORDS + 40:
            text = " ".join(words[:MAX_REPLY_WORDS]).rstrip(",;:") + "…"
        actions = []
        for action in reply.get("actions") or []:
            if not isinstance(action, dict) or action.get("kind") not in ACTION_KINDS:
                continue
            symbol = action.get("ticker")
            if not isinstance(symbol, str) or not re.fullmatch(r"[A-Z][A-Z0-9.\-]{0,9}", symbol):
                continue
            if action["kind"] == "open_memo" and symbol not in tickers:
                continue
            if action["kind"] == "run_analysis" and not desk["budget"].get("can_run"):
                continue
            label = action.get("label") if isinstance(action.get("label"), str) and action["label"].strip() else (
                f"Open {symbol} analysis" if action["kind"] == "open_memo" else f"Analyze {symbol}")
            actions.append({"kind": action["kind"], "ticker": symbol, "cik": ciks.get(symbol), "label": label[:60]})
        suggestions = [s.strip()[:80] for s in reply.get("suggestions") or [] if isinstance(s, str) and s.strip()][:3]
        return {"text": text, "actions": actions[:3], "suggestions": suggestions}

    def offline(self, desk: dict, messages: list, ticker) -> dict:
        """Templated reply built from the desk alone, used whenever the model is unavailable: the focus
        company's summary, or the first three desk companies, with open_memo actions."""
        companies = desk["companies"]
        focus = self._focus(desk, messages, ticker)
        if focus:
            memo = next(c for c in companies if c["ticker"] == focus)
            text = (f"I can't talk it through live right now, but here's where Kea stands on {memo['company']}. {memo['summary']} "
                    f"Open the full analysis for the reasons, the risks and what would change the view.")
            actions = [{"kind": "open_memo", "ticker": focus, "cik": memo.get("cik"), "label": f"Open {focus} analysis"}]
        elif companies:
            top = companies[:3]
            lines = " ".join(f"{c['company']} is a {c['label']} ({c['conviction']} conviction)." for c in top)
            text = (f"Hi. I'm offline for conversation at the moment, so here's the short version of today's desk. {lines} "
                    "Tap any of them for the full reasoning.")
            actions = [{"kind": "open_memo", "ticker": c["ticker"], "cik": c.get("cik"), "label": f"Open {c['ticker']}"} for c in top]
        else:
            text = "Hi. I don't have any published analyses yet, and I'm offline for conversation right now."
            actions = []
        return {"text": text, "actions": actions, "suggestions": [f"What's the case for {c['ticker']}?" for c in companies[:2]]}

    def respond(self, body, *, profile: dict | None = None) -> dict:
        """`profile`, when given (the server read it for a signed-in user), replaces any profile in the body."""
        messages, ticker, sent = validate_request_with_profile(body)
        data, desk = self.payload(messages, ticker, profile if profile is not None else sent)
        if self.dependencies is None:
            return {"status": "offline", "reply": self.offline(desk, messages, ticker)}
        try:
            with self.dependencies() as dependencies:
                if dependencies is None:
                    return {"status": "offline", "reply": self.offline(desk, messages, ticker)}
                provider, ledger = dependencies
                reservation = ledger.reserve(f"analyst-chat:{uuid.uuid4()}", self.limits.maximum_cost_usd)
                try:
                    started = time.monotonic()
                    result = provider.reply(data, self.limits)
                except Exception:
                    ledger.retain_unknown(reservation)
                    raise
                ledger.settle(reservation, Decimal(result["usage"]["cost_usd"]))
                if time.monotonic() - started > self.limits.deadline_seconds:
                    raise ModelProviderError("The reply took too long.")
        except Exception:
            return {"status": "offline", "reply": self.offline(desk, messages, ticker)}
        reply = self._clean(result["reply"], desk)
        if not reply["text"]:
            return {"status": "offline", "reply": self.offline(desk, messages, ticker)}
        return {"status": "online", "reply": reply}
