"""Claude calls for the analyst pipeline, with the lab's cost ledger and hard cap.

Ported from analyst-lab/providers.py (Claude path) to the standard library: the
backend has no third-party packages, so the Messages API is called over HTTPS with
urllib and read as a server-sent event stream. Every call appends one row to the
same ledger.jsonl the lab writes, in the same shape, so LAB_BUDGET_USD means the
same thing here as in the lab. Keys are read from the environment or the .env file
named by KEA_ANALYST_ENV and are never printed, logged or returned.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import threading
import time
from urllib import error, request

ENDPOINT = "https://api.anthropic.com/v1/messages"
API_VERSION = "2026-10-21"
FALLBACK_BETA = "server-side-fallback-2026-07-01"
# USD per million tokens: (input, cached input, output); the lab's table of 2026-11-25.
MODELS = {
    "haiku": {"id": "claude-haiku-5-5", "price": (0.10, 0.01, 0.50)},
    "sonnet": {"id": "claude-sonnet-5-5", "price": (2.00, 0.10, 10.00)},
}
SEARCH_FEE_USD = 0.01
_ledger_lock = threading.Lock()


class BudgetExceeded(RuntimeError):
    """The ledger total has reached LAB_BUDGET_USD; no further paid calls are made."""

    pass


class ProviderError(RuntimeError):
    """The key is missing or the Messages API call failed or returned something unusable."""

    pass


def read_env_file(path) -> dict:
    """Parse KEY=value lines from a .env file (quotes stripped, # lines skipped); {} if the path is unset or missing."""
    values = {}
    if path and Path(path).is_file():
        for line in Path(path).read_text().splitlines():
            if "=" in line and not line.lstrip().startswith("#"):
                key, value = line.split("=", 1)
                values[key.strip()] = value.strip().strip('"').strip("'")
    return values


class LabBudget:
    """The lab's cap (LAB_BUDGET_USD) against the lab's ledger total."""

    def __init__(self, *, env_file=None, ledger=None, estimate: float = 7.0, environ=None):
        environ = os.environ if environ is None else environ
        env_file = env_file or environ.get("KEA_ANALYST_ENV")
        file_values = read_env_file(env_file)
        merged = {**file_values, **{k: v for k, v in environ.items() if k in ("ANTHROPIC_API_KEY", "LAB_BUDGET_USD")}}
        self._key = merged.get("ANTHROPIC_API_KEY") or None
        # The document fetchers read these two from the environment, as in the lab.
        self.document_settings = {k: file_values[k] for k in ("SEC_USER_AGENT", "ALPHAVANTAGE_API_KEY") if file_values.get(k)}
        try:
            self.cap = float(merged.get("LAB_BUDGET_USD", "0"))
        except ValueError:
            self.cap = 0.0
        ledger = ledger or environ.get("KEA_ANALYST_LEDGER") or (Path(env_file).parent / "ledger.jsonl" if env_file else None)
        self.ledger = Path(ledger) if ledger else None
        self.estimate = float(estimate)

    @property
    def configured(self) -> bool:
        """True only with a key, a ledger path and a positive cap."""
        return bool(self._key) and self.ledger is not None and self.cap > 0

    def api_key(self) -> str:
        """The Anthropic key; raises ProviderError when it is not configured."""
        if not self._key:
            raise ProviderError("The analyst model key is not configured.")
        return self._key

    def spent(self) -> float:
        """Sum of cost_usd over every ledger row, re-read from disk on each call; unreadable rows count as 0."""
        if self.ledger is None or not self.ledger.exists():
            return 0.0
        total = 0.0
        with _ledger_lock:
            for line in self.ledger.read_text().splitlines():
                if line.strip():
                    try:
                        total += float(json.loads(line).get("cost_usd") or 0)
                    except (ValueError, TypeError, AttributeError):
                        continue
        return total

    def remaining(self):
        """Dollars left under the cap, floored at 0, or None when the budget is not configured."""
        if not self.configured:
            return None
        return max(self.cap - self.spent(), 0.0)

    def can_cover(self, amount: float) -> bool:
        """True when configured and at least `amount` dollars remain under the cap."""
        remaining = self.remaining()
        return remaining is not None and remaining >= amount

    def record(self, row: dict) -> None:
        """Append one JSON row to the ledger under the module lock; a no-op without a ledger path."""
        if self.ledger is None:
            return
        with _ledger_lock:
            with self.ledger.open("a") as handle:
                handle.write(json.dumps(row) + "\n")

    def check(self) -> None:
        """Raise BudgetExceeded once spending has reached the cap."""
        if self.spent() >= self.cap:
            raise BudgetExceeded(f"The analysis budget is used up (${self.spent():.2f} of ${self.cap:.2f}).")


def _post_stream(body: dict, key: str, *, timeout: float, beta: str | None):
    headers = {"x-api-key": key, "anthropic-version": API_VERSION, "content-type": "application/json", "accept": "text/event-stream"}
    if beta:
        headers["anthropic-beta"] = beta
    req = request.Request(ENDPOINT, data=json.dumps(body).encode(), method="POST", headers=headers)
    return request.urlopen(req, timeout=timeout)


def read_events(lines):
    """Turn an SSE byte-line iterator into a final message: content blocks, usage, stop reason."""
    blocks, usage, stop, event = {}, {}, None, None
    partial = {}
    for raw in lines:
        line = raw.decode("utf-8").rstrip("\r\n") if isinstance(raw, bytes) else raw.rstrip("\r\n")
        if line.startswith("event:"):
            event = line[6:].strip()
            continue
        if not line.startswith("data:"):
            continue
        data = json.loads(line[5:].strip())
        kind = data.get("type", event)
        if kind == "message_start":
            usage.update((data.get("message") or {}).get("usage") or {})
        elif kind == "content_block_start":
            blocks[data["index"]] = dict(data["content_block"])
            if blocks[data["index"]].get("type") == "text":
                blocks[data["index"]]["text"] = blocks[data["index"]].get("text") or ""
        elif kind == "content_block_delta":
            delta = data.get("delta") or {}
            block = blocks.setdefault(data["index"], {"type": "text", "text": ""})
            if delta.get("type") == "text_delta":
                block["text"] = block.get("text", "") + delta.get("text", "")
            elif delta.get("type") == "input_json_delta":
                partial[data["index"]] = partial.get(data["index"], "") + delta.get("partial_json", "")
        elif kind == "content_block_stop":
            index = data.get("index")
            if index in partial:
                try:
                    blocks[index]["input"] = json.loads(partial.pop(index) or "{}")
                except ValueError:
                    blocks[index]["input"] = {}
        elif kind == "message_delta":
            stop = (data.get("delta") or {}).get("stop_reason") or stop
            for k, v in (data.get("usage") or {}).items():
                usage[k] = v
        elif kind == "error":
            raise ProviderError("The model service returned an error mid-stream.")
    return [blocks[i] for i in sorted(blocks)], usage, stop


class ClaudeClient:
    """`transport(body, key, timeout, beta)` returns an iterable of SSE lines; injectable for tests."""

    def __init__(self, budget: LabBudget, *, transport=None, tag: dict | None = None):
        self.budget = budget
        self.transport = transport
        self.tag = dict(tag or {})

    def _stream(self, body: dict, *, beta=None, timeout=1500.0):
        key = self.budget.api_key()
        last = None
        for attempt in range(3):
            try:
                if self.transport is not None:
                    return read_events(self.transport(body, key, timeout, beta))
                with _post_stream(body, key, timeout=timeout, beta=beta) as response:
                    return read_events(response)
            except error.HTTPError as exc:
                last = f"HTTP {exc.code}"
                if exc.code not in (408, 429, 529) and exc.code < 500:
                    raise ProviderError(f"The model service refused the request ({last}).") from None
            except (error.URLError, TimeoutError, ConnectionError) as exc:
                last = type(exc).__name__
            time.sleep(5 * (attempt + 1))
        raise ProviderError(f"The model service failed after retries ({last}).")

    def _row(self, model, fresh, cached, out, started, stop, extra=None, cost=None):
        p_in, p_cached, p_out = MODELS[model]["price"]
        cost = cost if cost is not None else (fresh * p_in + cached * p_cached + out * p_out) / 1_000_000
        row = {"at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "setup": "kea-backend", **self.tag,
               "model": model, "model_id": MODELS[model]["id"], "input_tokens": fresh, "cached_input_tokens": cached,
               "output_tokens": out, **(extra or {}), "cost_usd": round(cost, 6), "seconds": round(time.time() - started, 1), "stop": stop}
        self.budget.record(row)

    def call(self, model: str, shared: str, task: str, *, role: str, effort: str = "medium", max_tokens: int = 40000) -> str:
        """One call: shared material first and cacheable, the role's task after. Returns the text."""
        self.budget.check()
        spec = MODELS[model]
        body = {"model": spec["id"], "max_tokens": max_tokens, "stream": True, "output_config": {"effort": effort},
                "system": [{"type": "text", "text": shared, "cache_control": {"type": "ephemeral"}}],
                "messages": [{"role": "user", "content": task}]}
        beta = None
        if model == "sonnet":
            body["fallbacks"] = "default"
            beta = FALLBACK_BETA
        started = time.time()
        blocks, usage, stop = self._stream(body, beta=beta)
        cached = usage.get("cache_read_input_tokens") or 0
        fresh = (usage.get("input_tokens") or 0) + (usage.get("cache_creation_input_tokens") or 0)
        self._row(model, fresh, cached, usage.get("output_tokens") or 0, started, stop, {"role": role})
        if stop == "refusal":
            raise ProviderError("The model declined this request.")
        return "".join(b.get("text", "") for b in blocks if b.get("type") == "text")

    def call_with_search(self, model: str, system: str, task: str, *, role: str, max_searches: int = 5,
                         effort: str = "medium", max_tokens: int = 16000):
        """A call that may search the web, capped at `max_searches`. Returns (text, results the tool returned)."""
        self.budget.check()
        spec = MODELS[model]
        messages = [{"role": "user", "content": task}]
        fresh = written = cached = out = searches = 0
        results, text, stop = [], "", None
        started = time.time()
        for _ in range(6):  # a paused turn is resumed by sending the partial reply back
            body = {"model": spec["id"], "max_tokens": max_tokens, "stream": True, "output_config": {"effort": effort},
                    "system": system, "messages": messages,
                    "tools": [{"type": "web_search_20250305", "name": "web_search", "max_uses": max_searches}]}
            blocks, usage, stop = self._stream(body)
            fresh += usage.get("input_tokens") or 0
            written += usage.get("cache_creation_input_tokens") or 0
            cached += usage.get("cache_read_input_tokens") or 0
            out += usage.get("output_tokens") or 0
            searches += ((usage.get("server_tool_use") or {}).get("web_search_requests") or 0)
            for block in blocks:
                if block.get("type") == "web_search_tool_result" and isinstance(block.get("content"), list):
                    results += [{"url": item.get("url"), "title": item.get("title")} for item in block["content"] if item.get("url")]
                elif block.get("type") == "text":
                    text += block.get("text", "")
            if stop != "pause_turn":
                break
            messages.append({"role": "assistant", "content": [b for b in blocks if b.get("type") != "thinking" or b.get("signature")]})
        p_in, p_cached, p_out = spec["price"]
        cost = (fresh * p_in + written * p_in * 1.25 + cached * p_cached + out * p_out) / 1_000_000 + searches * SEARCH_FEE_USD
        self._row(model, fresh + written, cached, out, started, stop, {"role": role, "searches": searches}, cost=cost)
        if stop == "refusal":
            raise ProviderError("The model declined this request.")
        return text, results


def parse_json(text: str) -> dict:
    """Pull the JSON object out of a reply, with or without a code fence."""
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        raise ValueError("No JSON object in the reply.")
    return json.loads(text[start:end + 1])
