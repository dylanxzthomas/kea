"""Model calls with a cost ledger and a hard spending cap.

Claude goes through the official Anthropic SDK. DeepSeek and Qwen expose a
chat-completions HTTP API and are called with the standard library.
Keys are read from the environment or analyst-lab/.env and never printed.
Only the public evidence file is ever sent.
"""
from __future__ import annotations

import json
import os
import threading
import time
from datetime import datetime, timezone
from pathlib import Path
from urllib import error, request

LAB = Path(__file__).resolve().parent
LEDGER = LAB / "ledger.jsonl"
_lock = threading.Lock()

# USD per million tokens: (input, cached input, output). Read from each
# provider's own pricing page on 2026-11-25.
MODELS = {
    "haiku":         {"provider": "claude",   "id": "claude-haiku-5-5",  "price": (0.10, 0.01, 0.50)},
    "sonnet":        {"provider": "claude",   "id": "claude-sonnet-5-5", "price": (2.00, 0.10, 10.00)},
    "opus":          {"provider": "claude",   "id": "claude-opus-5-5",   "price": (4.00, 0.20, 20.00)},
    "deepseek-flash": {"provider": "deepseek", "id": "deepseek-flash",    "price": (0.15, 0.003, 0.60)},
    "deepseek-pro":  {"provider": "deepseek", "id": "deepseek-v4-pro",   "price": (0.66, 0.022, 1.98)},
    "qwen-flash":    {"provider": "qwen",     "id": "qwen3.8-flash",     "price": (0.15, 0.015, 0.47)},
    "qwen-max":      {"provider": "qwen",     "id": "qwen4-max",         "price": (1.50, 0.15, 4.50)},
    "fake":          {"provider": "fake",     "id": "fake",              "price": (0.0, 0.0, 0.0)},
}
ENDPOINTS = {
    "deepseek": ("https://api.deepseek.com/chat/completions", "DEEPSEEK_API_KEY"),
    "qwen": ("https://dashscope-intl.aliyuncs.com/compatible-mode/v1/chat/completions", "DASHSCOPE_API_KEY"),
}


class BudgetExceeded(RuntimeError):
    pass


class ProviderError(RuntimeError):
    pass


def _load_env() -> None:
    path = LAB / ".env"
    if path.exists():
        for line in path.read_text().splitlines():
            if "=" in line and not line.lstrip().startswith("#"):
                key, value = line.split("=", 1)
                os.environ.setdefault(key.strip(), value.strip().strip('"').strip("'"))


_load_env()


def spent() -> float:
    if not LEDGER.exists():
        return 0.0
    return sum(json.loads(line)["cost_usd"] for line in LEDGER.read_text().splitlines() if line.strip())


def budget() -> float:
    return float(os.environ.get("LAB_BUDGET_USD", "25"))


def _deepseek_peak(now: datetime) -> bool:
    """DeepSeek doubles its price 01:00-04:00 and 06:00-10:00 UTC on weekdays."""
    return now.weekday() < 5 and (1 <= now.hour < 4 or 6 <= now.hour < 10)


def _cost(model: str, fresh_in: int, cached_in: int, out: int, now: datetime) -> float:
    p_in, p_cached, p_out = MODELS[model]["price"]
    cost = (fresh_in * p_in + cached_in * p_cached + out * p_out) / 1_000_000
    if MODELS[model]["provider"] == "deepseek" and _deepseek_peak(now):
        cost *= 2
    return cost


def _claude(spec: dict, shared: str, task: str, effort: str, max_tokens: int):
    import anthropic  # official SDK; installed in analyst-lab/.venv

    client = anthropic.Anthropic()
    with client.messages.stream(
        model=spec["id"],
        max_tokens=max_tokens,
        output_config={"effort": effort},
        # Shared material first and marked cacheable, so every role on the same
        # model reuses it. The role's own instructions come after.
        system=[{"type": "text", "text": shared, "cache_control": {"type": "ephemeral"}}],
        messages=[{"role": "user", "content": task}],
    ) as stream:
        message = stream.get_final_message()
    if message.stop_reason == "refusal":
        raise ProviderError("The model declined this request.")
    text = "".join(block.text for block in message.content if block.type == "text")
    usage = message.usage
    cached = usage.cache_read_input_tokens or 0
    fresh = usage.input_tokens + (usage.cache_creation_input_tokens or 0)
    return text, fresh, cached, usage.output_tokens, message.stop_reason


def _chat(provider: str, spec: dict, shared: str, task: str, max_tokens: int):
    url, key_name = ENDPOINTS[provider]
    key = os.environ.get(key_name)
    if not key:
        raise ProviderError(f"{key_name} is not set.")
    body = json.dumps({
        "model": spec["id"], "max_tokens": max_tokens,
        "messages": [{"role": "system", "content": shared}, {"role": "user", "content": task}],
    }).encode()
    req = request.Request(url, data=body, method="POST",
                          headers={"Authorization": "Bearer " + key, "Content-Type": "application/json"})
    last = None
    for attempt in range(3):
        try:
            with request.urlopen(req, timeout=1500) as resp:
                data = json.loads(resp.read())
            break
        except error.HTTPError as exc:
            last = f"HTTP {exc.code}"
            if exc.code not in (408, 429) and exc.code < 500:
                raise ProviderError(f"{provider} returned {last}.") from None
        except (error.URLError, TimeoutError) as exc:
            last = type(exc).__name__
        time.sleep(5 * (attempt + 1))
    else:
        raise ProviderError(f"{provider} failed after retries ({last}).")
    choice = data["choices"][0]
    usage = data.get("usage", {})
    total_in = usage.get("prompt_tokens", 0)
    cached = usage.get("prompt_cache_hit_tokens") or (usage.get("prompt_tokens_details") or {}).get("cached_tokens") or 0
    return choice["message"].get("content") or "", total_in - cached, cached, usage.get("completion_tokens", 0), choice.get("finish_reason")


def _fake(task: str):
    """Canned reply for testing the pipeline without spending anything."""
    if '"challenges"' in task:
        reply = {"challenges": [{"target_claim": "t", "challenge": "c", "evidence": "e", "severity": "low", "proposed_change": "none"}], "figures_cited": []}
    elif '"scores"' in task:
        reply = {"scores": {str(i): 1 for i in range(1, 7)}, "must_find": [], "notes": "fake"}
    else:
        reply = {"rating": "Hold", "summary": "fake", "deciding_assumptions": [], "method_choices": [],
                 "outside_filing_evidence_used": [], "figures_cited": [], "would_change_view": [], "data_gaps": []}
    return "```json\n" + json.dumps(reply) + "\n```", 1000, 0, 200, "stop"


def call(model: str, shared: str, task: str, *, tag: dict, effort: str = "medium", max_tokens: int = 40000) -> str:
    """One model call. Logs tokens, cost and time to the ledger. Returns the text."""
    spec = MODELS[model]
    with _lock:
        if spent() >= budget():
            raise BudgetExceeded(f"Spent ${spent():.2f} of the ${budget():.2f} cap. Raise LAB_BUDGET_USD to continue.")
    started = time.time()
    if spec["provider"] == "claude":
        text, fresh, cached, out, stop = _claude(spec, shared, task, effort, max_tokens)
    elif spec["provider"] == "fake":
        text, fresh, cached, out, stop = _fake(task)
    else:
        text, fresh, cached, out, stop = _chat(spec["provider"], spec, shared, task, max_tokens)
    now = datetime.now(timezone.utc)
    row = {"at": now.isoformat(timespec="seconds"), **tag, "model": model, "model_id": spec["id"],
           "input_tokens": fresh, "cached_input_tokens": cached, "output_tokens": out,
           "cost_usd": round(_cost(model, fresh, cached, out, now), 6),
           "seconds": round(time.time() - started, 1), "stop": stop}
    with _lock:
        with LEDGER.open("a") as handle:
            handle.write(json.dumps(row) + "\n")
    return text


def parse_json(text: str) -> dict:
    """Pull the JSON object out of a reply, with or without a code fence."""
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        raise ValueError("No JSON object in the reply.")
    return json.loads(text[start:end + 1])


SEARCH_FEE_USD = 0.01   # per web search, on top of tokens


def call_with_search(model: str, system: str, task: str, *, tag: dict, max_searches: int = 5,
                     effort: str = "medium", max_tokens: int = 16000) -> tuple[str, list[dict]]:
    """One Claude call that may search the web, capped at `max_searches`.

    Returns the reply text and every search result the tool actually returned
    (url and title), so cited sources can be checked against them by code.
    """
    import anthropic

    spec = MODELS[model]
    with _lock:
        if spent() >= budget():
            raise BudgetExceeded(f"Spent ${spent():.2f} of the ${budget():.2f} cap. Raise LAB_BUDGET_USD to continue.")
    client = anthropic.Anthropic()
    started = time.time()
    messages = [{"role": "user", "content": task}]
    fresh = written = cached = out = searches = 0
    results, text, stop = [], "", None
    for _ in range(6):   # a paused turn is resumed by sending the partial reply back
        with client.messages.stream(
            model=spec["id"], max_tokens=max_tokens, output_config={"effort": effort},
            system=system, messages=messages,
            tools=[{"type": "web_search_20250305", "name": "web_search", "max_uses": max_searches}],
        ) as stream:
            message = stream.get_final_message()
        usage = message.usage
        fresh += usage.input_tokens
        written += usage.cache_creation_input_tokens or 0
        cached += usage.cache_read_input_tokens or 0
        out += usage.output_tokens
        searches += getattr(getattr(usage, "server_tool_use", None), "web_search_requests", 0) or 0
        for block in message.content:
            if block.type == "web_search_tool_result" and isinstance(block.content, list):
                results += [{"url": item.url, "title": item.title} for item in block.content if getattr(item, "url", None)]
            elif block.type == "text":
                text += block.text
        stop = message.stop_reason
        if stop != "pause_turn":
            break
        messages.append({"role": "assistant", "content": message.content})
    if stop == "refusal":
        raise ProviderError("The model declined this request.")
    p_in, p_cached, p_out = spec["price"]
    cost = (fresh * p_in + written * p_in * 1.25 + cached * p_cached + out * p_out) / 1_000_000 + searches * SEARCH_FEE_USD
    row = {"at": datetime.now(timezone.utc).isoformat(timespec="seconds"), **tag, "model": model, "model_id": spec["id"],
           "input_tokens": fresh + written, "cached_input_tokens": cached, "output_tokens": out, "searches": searches,
           "cost_usd": round(cost, 6), "seconds": round(time.time() - started, 1), "stop": stop}
    with _lock:
        with LEDGER.open("a") as handle:
            handle.write(json.dumps(row) + "\n")
    return text, results
