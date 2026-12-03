"""Assemble the analyst desk and conversation for the private assistant runtime.

Configuration is by environment so the strict runtime config schema is unchanged:

- KEA_ANALYST_DESK=0 turns the desk off (it is on by default and read-only
  unless the next two are set).
- KEA_ANALYST_ENV: path to an .env file with ANTHROPIC_API_KEY and LAB_BUDGET_USD
  (the analyst lab's file). With it, new analyses can run, capped by that budget.
- KEA_ANALYST_LEDGER: the cost ledger the cap is counted against (default:
  ledger.jsonl beside KEA_ANALYST_ENV, which is the lab's own ledger).
- KEA_ANALYST_STATE: where run state and newly published memos are kept
  (default: analyst-desk/ beside the job database).
- KEA_ANALYST_ESTIMATE_USD: the per-analysis estimate used to refuse runs the
  budget cannot cover (default 7).

The conversation uses the runtime's existing OpenAI question model and budget
ledger when owner questions are configured; otherwise it answers offline.
"""
from __future__ import annotations

from contextlib import contextmanager
import os
from pathlib import Path

from .chat import AnalystChat, OpenAIAnalystChatProvider
from .claude import LabBudget
from .desk import AnalystDesk


def build_analyst(config, *, api_key, budget, sec_client=None, environ=None):
    """Returns (desk, chat), or (None, None) when switched off. Makes no network call."""
    environ = os.environ if environ is None else environ
    if environ.get("KEA_ANALYST_DESK", "1") == "0":
        return None, None
    state = Path(environ.get("KEA_ANALYST_STATE") or (Path(config.job_db).parent / "analyst-desk"))
    lab_budget = None
    pipeline = None
    if environ.get("KEA_ANALYST_ENV"):
        try:
            estimate = float(environ.get("KEA_ANALYST_ESTIMATE_USD", "7"))
        except ValueError:
            estimate = 7.0
        lab_budget = LabBudget(env_file=environ["KEA_ANALYST_ENV"], ledger=environ.get("KEA_ANALYST_LEDGER"),
                               estimate=estimate, environ=environ)
        if lab_budget.configured and sec_client is not None:
            from .pipeline import make_pipeline
            pipeline = make_pipeline(lab_budget, sec_client=sec_client, cache_dir=state / "documents")
    desk = AnalystDesk(state, budget=lab_budget, pipeline=pipeline)
    dependencies = None
    questions = getattr(config, "questions", None)
    if questions is not None and api_key:
        @contextmanager
        def dependencies():
            with budget() as ledger:
                yield (OpenAIAnalystChatProvider(api_key, questions.model, questions.rates,
                                                 reasoning_effort=questions.reasoning_effort), ledger)
    return desk, AnalystChat(desk, dependencies=dependencies)
