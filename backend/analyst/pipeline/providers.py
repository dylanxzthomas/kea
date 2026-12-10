"""The lab's `providers` interface over backend/analyst/claude.py, for the ported modules.

`configure(budget, transport=None)` is called once by the pipeline before any call.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from ..claude import BudgetExceeded, ClaudeClient, ProviderError, parse_json  # noqa: F401

_budget = None
_transport = None


def configure(budget, transport=None) -> None:
    """Set the module-wide budget (LabBudget) and optional test transport for every later call."""
    global _budget, _transport
    _budget, _transport = budget, transport


def _client(tag: dict) -> ClaudeClient:
    if _budget is None:
        raise ProviderError("The analyst pipeline is not configured.")
    return ClaudeClient(_budget, transport=_transport, tag={k: v for k, v in tag.items() if k != "role"})


def spent() -> float:
    """Ledger total so far, or 0 when unconfigured."""
    return _budget.spent() if _budget is not None else 0.0


def budget() -> float:
    """The cap in dollars (not the budget object; see budget_object), or 0 when unconfigured."""
    return _budget.cap if _budget is not None else 0.0


def call(model: str, shared: str, task: str, *, tag: dict, effort: str = "medium", max_tokens: int = 40000) -> str:
    """One model call through ClaudeClient; `tag['role']` becomes the ledger role, the rest the ledger tag."""
    return _client(tag).call(model, shared, task, role=str(tag.get("role", "call")), effort=effort, max_tokens=max_tokens)


def call_with_search(model: str, system: str, task: str, *, tag: dict, max_searches: int = 5,
                     effort: str = "medium", max_tokens: int = 16000):
    """One model call with web search; returns (text, search results) as ClaudeClient.call_with_search does."""
    return _client(tag).call_with_search(model, system, task, role=str(tag.get("role", "search")), max_searches=max_searches,
                                         effort=effort, max_tokens=max_tokens)


def budget_object():
    """The configured budget, for steps that make their own clients (fanout.py)."""
    if _budget is None:
        raise ProviderError("The analyst pipeline is not configured.")
    return _budget


def transport():
    """The configured transport (None in production)."""
    return _transport
