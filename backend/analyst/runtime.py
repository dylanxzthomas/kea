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

News scans (analyst-news-v1) use the same budget and ledger; without KEA_ANALYST_ENV,
stored scans are still served but new ones are refused.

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
from .newsscan import NewsScanner, company_name


def build_analyst(config, *, api_key, budget, sec_client=None, environ=None, market_data=None):
    """Returns (desk, chat), or (None, None) when switched off. Makes no network call."""
    environ = os.environ if environ is None else environ
    if environ.get("KEA_ANALYST_DESK", "1") == "0":
        return None, None
    state = Path(environ.get("KEA_ANALYST_STATE") or (Path(config.job_db).parent / "analyst-desk"))
    lab_budget = None
    pipeline = None
    # Latest daily closes for new analyses and published calls: the server's Alpaca IEX service when it has
    # keys, then Alpha Vantage (personal use) with the key in the analyst's env file. Neither: stored closes.
    from .claude import read_env_file
    from .pricing import AlphaVantageCloses, FallbackCloses, MarketCloses
    alpaca = MarketCloses(market_data, state_path=state / "closes.json") if market_data is not None else None
    av_key = read_env_file(environ.get("KEA_ANALYST_ENV")).get("ALPHAVANTAGE_API_KEY") if environ.get("KEA_ANALYST_ENV") else None
    alpha = AlphaVantageCloses(av_key, state_path=state / "av-closes.json") if av_key else None
    prices = FallbackCloses(alpaca, alpha) if (alpaca or alpha) else None
    if environ.get("KEA_ANALYST_ENV"):
        try:
            estimate = float(environ.get("KEA_ANALYST_ESTIMATE_USD", "7"))
        except ValueError:
            estimate = 7.0
        lab_budget = LabBudget(env_file=environ["KEA_ANALYST_ENV"], ledger=environ.get("KEA_ANALYST_LEDGER"),
                               estimate=estimate, environ=environ)
        if lab_budget.configured and sec_client is not None:
            from .pipeline import make_pipeline
            pipeline = make_pipeline(lab_budget, sec_client=sec_client, cache_dir=state / "documents", prices=prices)
    desk = AnalystDesk(state, budget=lab_budget, pipeline=pipeline, prices=prices)
    gather = None
    if lab_budget is not None and lab_budget.configured:
        def gather(name, ticker, cik, today):
            from .pipeline import fanout
            tag = {"setup": "kea-news-scan", "cik": cik or "", "ticker": ticker}
            provider = fanout.select_provider(lab_budget, environ=environ, tag=tag)
            return fanout.gather(name=name, ticker=ticker, today=today, budget=lab_budget, provider=provider, tag=tag)
    evidence_dir = Path(__file__).resolve().parent / "pipeline" / "assets" / "evidence"
    # Strategy lenses read the prepared evidence and anything built on demand (no new SEC calls), daily.
    from .lenses import Lenses
    desk.lenses = Lenses(state, desk=desk, evidence_dirs=[evidence_dir, state / "documents" / "evidence"])
    desk.news = NewsScanner(state, budget=lab_budget if gather else None, gather=gather,
                            name_of=lambda ticker, cik: company_name(ticker, cik, desk=desk, evidence_dir=evidence_dir))
    dependencies = None
    questions = getattr(config, "questions", None)
    if questions is not None and api_key:
        @contextmanager
        def dependencies():
            with budget() as ledger:
                yield (OpenAIAnalystChatProvider(api_key, questions.model, questions.rates,
                                                 reasoning_effort=questions.reasoning_effort), ledger)
    return desk, AnalystChat(desk, dependencies=dependencies)
