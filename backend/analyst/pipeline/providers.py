"""The lab's `providers` interface over backend/analyst/claude.py, for the ported modules.

`configure(budget, transport=None)` is called once by the pipeline before any call."""
from __future__ import annotations

from ..claude import BudgetExceeded, ClaudeClient, ProviderError, parse_json  # noqa: F401

_budget = None
_transport = None


def configure(budget, transport=None) -> None:
    global _budget, _transport
    _budget, _transport = budget, transport


def _client(tag: dict) -> ClaudeClient:
    if _budget is None:
        raise ProviderError("The analyst pipeline is not configured.")
    return ClaudeClient(_budget, transport=_transport, tag={k: v for k, v in tag.items() if k != "role"})


def spent() -> float:
    return _budget.spent() if _budget is not None else 0.0


def budget() -> float:
    return _budget.cap if _budget is not None else 0.0


def call(model: str, shared: str, task: str, *, tag: dict, effort: str = "medium", max_tokens: int = 40000) -> str:
    return _client(tag).call(model, shared, task, role=str(tag.get("role", "call")), effort=effort, max_tokens=max_tokens)


def call_with_search(model: str, system: str, task: str, *, tag: dict, max_searches: int = 5,
                     effort: str = "medium", max_tokens: int = 16000):
    return _client(tag).call_with_search(model, system, task, role=str(tag.get("role", "search")), max_searches=max_searches,
                                         effort=effort, max_tokens=max_tokens)


def budget_object():
    """The configured budget, for steps that make their own clients (fanout.py)."""
    if _budget is None:
        raise ProviderError("The analyst pipeline is not configured.")
    return _budget


def transport():
    return _transport
