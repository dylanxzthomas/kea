"""The analyst desk: published memos, their ranking, and new analysis runs.

Published memos are JSON files in the analyst contract shape (backend/analyst/publish.py).
The packaged set lives in backend/analyst/published/; memos produced by a run on
this server are written to <state_dir>/published/ and take precedence by ticker.
Labels come from rank, so every read re-ranks the whole set against the stored
baseline. One worker thread runs one analysis at a time; run state is a small JSON
file so a restart shows what happened. A run interrupted by a restart is marked
failed, never silently retried (it would spend again).

Design: docs/design/analyst.md
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import tempfile
import threading

from . import pricing, publish
from . import trace as trace_builder

PACKAGED = Path(__file__).resolve().parent / "published"
TICKER = re.compile(r"[A-Z][A-Z0-9.\-]{0,9}")
CIK = re.compile(r"[0-9]{10}")
STATUSES = ("queued", "reading", "researching", "writing", "checking", "published", "failed")
ACTIVE = {"queued", "reading", "researching", "writing", "checking"}
DESK_FIELDS = ("ticker", "company", "cik", "label", "conviction", "implied_annual_return", "required_return",
               "share_price", "price_date", "written_on", "summary", "runs_agree",
               "buy_below", "priced_about_right_at", "avoid_above", "rank", "ranked_among", "business",
               "current_price", "current_price_date", "price_source", "repriced", "since_call_return", "label_changed_since_call",
               "called_on", "called_price", "called_label")


class RunRefused(ValueError):
    """A run the desk will not start; the message is safe to show."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def valid_ticker(value) -> bool:
    return isinstance(value, str) and TICKER.fullmatch(value) is not None


def valid_cik(value) -> bool:
    return isinstance(value, str) and CIK.fullmatch(value) is not None


def _write_json(path: Path, payload) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=path.name, suffix=".tmp")
    try:
        with os.fdopen(handle, "w") as stream:
            json.dump(payload, stream, ensure_ascii=False, indent=1)
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise


class AnalystDesk:
    """`budget` is an object with `remaining()` (float or None), `estimate` (float) and `can_cover(amount)`.
    `pipeline(ticker, cik, progress)` returns the memo dict to publish or raises; `progress(status, step)`
    reports each stage. Both are injectable so tests never reach a provider."""

    def __init__(self, state_dir: Path, *, budget=None, pipeline=None, packaged_dir: Path = PACKAGED, now=utc_now, start_worker=True,
                 prices=None):
        self.state_dir = Path(state_dir)
        self.packaged_dir = Path(packaged_dir)
        self.budget = budget
        self.pipeline = pipeline
        # Latest daily closes (pricing.MarketCloses) or None: published calls are then served as published.
        self.prices = prices
        self.now = now
        self._lock = threading.Lock()
        self._wake = threading.Condition(self._lock)
        self._closing = False
        self._runs_path = self.state_dir / "analyst-runs.json"
        self._runs = self._load_runs()
        self._thread = None
        if start_worker and pipeline is not None:
            self._thread = threading.Thread(target=self._work, name="kea-analyst-worker", daemon=True)
            self._thread.start()
        self._price_thread = None
        if start_worker and prices is not None:
            self._price_thread = threading.Thread(target=self._keep_prices, name="kea-analyst-prices", daemon=True)
            self._price_thread.start()

    # ---- published set -------------------------------------------------
    def _memo_files(self) -> dict:
        files = {}
        for folder in (self.packaged_dir, self.state_dir / "published"):
            if folder.is_dir():
                for path in sorted(folder.glob("*.json")):
                    if valid_ticker(path.stem):
                        files[path.stem] = path
        return files

    def _baseline(self) -> dict:
        path = self.packaged_dir / "ranking-baseline.json"
        try:
            return dict(json.loads(path.read_text())["gaps"])
        except (OSError, ValueError, KeyError, TypeError):
            return {}

    def _memos(self) -> dict:
        memos = {}
        for ticker, path in self._memo_files().items():
            try:
                memo = json.loads(path.read_text())
            except (OSError, ValueError):
                continue
            if isinstance(memo, dict) and memo.get("ticker") == ticker:
                memos[ticker] = memo
        if not memos:
            return memos
        # Today's arithmetic on the cases as published; the call as published stays frozen beside it.
        spread = publish.calibration_spread()
        for ticker in list(memos):
            close = self.prices.latest_close(ticker) if self.prices is not None else None
            memos[ticker] = pricing.reprice_memo(memos[ticker], close, spread=spread)
        current = {}
        for memo in memos.values():
            gap = memo.get("implied_gap")
            if gap is None and memo.get("implied_annual_return") is not None:
                gap = round(memo["implied_annual_return"] - memo["required_return"], 4)
            if gap is not None:
                current[memo["company"]] = gap
        places = publish.ranking(self._baseline(), current) if current else {}
        for memo in memos.values():
            place = places.get(memo["company"])
            if place:
                memo.update(place)
                memo["summary"] = publish.headline(memo["company"], memo["label"], memo["conviction"],
                                                   memo.get("implied_annual_return"), memo["required_return"])
            memo["label_changed_since_call"] = bool(memo.get("called_label")) and memo.get("label") != memo.get("called_label")
        return memos

    def memo(self, ticker: str):
        """One published memo, re-priced and re-ranked, with valuation cross-checks attached; None if unpublished."""
        if not valid_ticker(ticker):
            raise ValueError("Invalid ticker.")
        from .crosscheck import attach  # valuation cross-checks beside the published call
        return attach(self._memos().get(ticker))

    # ---- traces --------------------------------------------------------
    def trace(self, ticker: str):
        """How the published call was reached (analyst-trace-v1), or None. Kept traces come first; a memo
        published before traces were kept gets one rebuilt from the job's cached files and the ledger."""
        if not valid_ticker(ticker):
            raise ValueError("Invalid ticker.")
        found = None
        for folder in (self.state_dir / "traces", self.packaged_dir / "traces"):
            path = folder / f"{ticker}.json"
            try:
                found = json.loads(path.read_text())
                break
            except (OSError, ValueError):
                continue
        memo = self.memo(ticker)
        if found is None:
            if memo is None:
                return None
            ledger = getattr(self.budget, "ledger", None)
            found = trace_builder.from_published(memo, work_dir=self.state_dir / "documents" / "memos-work", ledger=ledger)
        if memo is not None and isinstance(found.get("calculation"), dict) and found.get("status", "published") == "published" \
                and found.get("written_on") == memo.get("written_on"):
            # The desk ranks on every read; the trace shows today's place.
            found["calculation"].update({k: memo.get(k) for k in ("rank", "ranked_among", "label")})
        return found

    def _save_trace(self, ticker: str) -> None:
        take = getattr(self.pipeline, "take_trace", None)
        if take is None:
            return
        try:
            trace = take()
            if not isinstance(trace, dict):
                return
            stamp = re.sub(r"[^0-9A-Za-z]", "", self.now())[:15] or "unknown"
            folder = self.state_dir / "traces"
            _write_json(folder / f"{ticker}.json", trace)
            _write_json(folder / f"{ticker}-{stamp}.json", trace)
        except Exception:
            pass  # a trace never decides whether a call is published

    def desk(self) -> dict:
        """The analyst-desk-v1 payload: every memo as a desk row sorted by implied minus required return
        (memos without an implied return last), recent runs, budget status and the coverage the pipeline offers."""
        memos = self._memos()
        def edge(m):
            implied = m.get("implied_annual_return")
            return -9 if implied is None else implied - m["required_return"]
        companies = [self._row(m) for m in sorted(memos.values(), key=edge, reverse=True)]
        with self._lock:
            runs = [dict(r) for r in sorted(self._runs.values(), key=lambda r: r.get("started_at") or "", reverse=True)]
        coverage = getattr(self.pipeline, "coverage", None)
        return {"schema_version": "analyst-desk-v1", "generated_at": self.now(), "budget": self.budget_status(),
                "companies": companies, "runs": runs,
                "can_analyze": [{"ticker": t, "cik": c} for t, c in sorted(coverage.items())] if coverage else [],
                "analyze_any_sec_filer": bool(getattr(self.pipeline, "any_filer", False))}

    @staticmethod
    def _row(memo: dict) -> dict:
        """A desk row. The summary is the memo's lead reason (the why); the call and its returns are
        separate fields, so the app never shows the same numbers twice."""
        row = {k: memo.get(k) for k in DESK_FIELDS}
        reasons = memo.get("reasons") or []
        lead = reasons[0].get("text") if reasons and isinstance(reasons[0], dict) else None
        row["headline"] = memo.get("summary")
        if isinstance(lead, str) and lead.strip():
            row["summary"] = lead.strip()
        return row

    def budget_status(self) -> dict:
        """Remaining dollars, the per-analysis estimate and whether it can be covered; can_run is False
        when no budget or pipeline is configured."""
        if self.budget is None or self.pipeline is None:
            return {"remaining_usd": None, "per_analysis_usd_estimate": None, "can_run": False}
        remaining = self.budget.remaining()
        return {"remaining_usd": None if remaining is None else round(remaining, 2),
                "per_analysis_usd_estimate": round(self.budget.estimate, 2),
                "can_run": bool(self.budget.can_cover(self.budget.estimate))}

    # ---- runs ----------------------------------------------------------
    def _load_runs(self) -> dict:
        try:
            raw = json.loads(self._runs_path.read_text())
        except (OSError, ValueError):
            return {}
        runs = {}
        for run in raw.get("runs", []) if isinstance(raw, dict) else []:
            if isinstance(run, dict) and valid_ticker(run.get("ticker")) and run.get("status") in STATUSES:
                if run["status"] in ACTIVE:
                    run.update(status="failed", step="The server restarted during this analysis. Nothing was published.",
                               error="interrupted", finished_at=run.get("finished_at") or utc_now())
                runs[run["ticker"]] = run
        return runs

    def _save_runs(self) -> None:
        _write_json(self._runs_path, {"schema_version": "analyst-runs-v1", "runs": list(self._runs.values())})

    def run(self, ticker: str):
        """A copy of the latest run record for a ticker, or None."""
        if not valid_ticker(ticker):
            raise ValueError("Invalid ticker.")
        with self._lock:
            run = self._runs.get(ticker)
            return dict(run) if run else None

    def start_run(self, ticker: str, cik) -> dict:
        """Queue an analysis and wake the worker. Raises RunRefused (message safe to show) when runs are
        disabled, another run is active (one at a time), the company is outside coverage without a CIK
        or with a mismatched one, or the budget can't cover the estimate."""
        if not valid_ticker(ticker) or (cik is not None and not valid_cik(cik)):
            raise ValueError("Invalid ticker or CIK.")
        if self.pipeline is None or self.budget is None:
            raise RunRefused("New analyses are not enabled on this server.")
        with self._lock:
            if any(r["status"] in ACTIVE for r in self._runs.values()):
                current = next(r for r in self._runs.values() if r["status"] in ACTIVE)
                if current["ticker"] == ticker:
                    raise RunRefused(f"An analysis of {ticker} is already running.")
                raise RunRefused(f"Kea is already analyzing {current['ticker']}. One analysis runs at a time.")
            coverage = getattr(self.pipeline, "coverage", None)
            any_filer = bool(getattr(self.pipeline, "any_filer", False))
            if coverage is not None and ticker not in coverage:
                if not any_filer:
                    raise RunRefused(f"Kea doesn't have {ticker}'s financial history prepared yet, so it can't analyze it today.")
                if cik is None:
                    raise RunRefused(f"Kea needs {ticker}'s SEC identity (CIK) to analyze a company outside its prepared set.")
            elif coverage is not None and cik is not None and coverage[ticker] != cik:
                raise RunRefused(f"The SEC identity sent for {ticker} doesn't match Kea's records.")
            if not self.budget.can_cover(self.budget.estimate):
                raise RunRefused("The analysis budget can't cover another full analysis. Raise the cap to run more.")
            run = {"ticker": ticker, "cik": cik, "status": "queued", "step": "Waiting to start.",
                   "started_at": self.now(), "finished_at": None, "cost_usd": 0.0, "error": None}
            self._runs[ticker] = run
            self._save_runs()
            self._wake.notify_all()
            return dict(run)

    def _update(self, ticker: str, **fields) -> None:
        with self._lock:
            run = self._runs.get(ticker)
            if run is None:
                return
            run.update(fields)
            self._save_runs()

    def _next(self):
        with self._lock:
            while not self._closing:
                queued = [r for r in self._runs.values() if r["status"] == "queued"]
                if queued:
                    return dict(sorted(queued, key=lambda r: r["started_at"])[0])
                self._wake.wait(timeout=5)
        return None

    def run_once(self, run: dict) -> None:
        """Run one queued analysis to completion. Public so tests can drive it without the thread."""
        ticker, cik = run["ticker"], run.get("cik")
        spent_before = self.budget.spent() if hasattr(self.budget, "spent") else None
        def progress(status, step):
            if status not in ACTIVE:
                raise ValueError("Unknown progress status.")
            cost = None if spent_before is None else round(max(self.budget.spent() - spent_before, 0.0), 4)
            self._update(ticker, status=status, step=step, **({} if cost is None else {"cost_usd": cost}))
        try:
            progress("reading", "Reading the company's filings.")
            memo = self.pipeline(ticker, cik, progress)
            if not isinstance(memo, dict) or memo.get("ticker") != ticker:
                raise ValueError("The analysis did not produce a memo for this company.")
            memo = self._freeze_call(memo)
            _write_json(self.state_dir / "published" / f"{ticker}.json", memo)
            self._save_trace(ticker)
            cost = None if spent_before is None else round(max(self.budget.spent() - spent_before, 0.0), 4)
            self._update(ticker, status="published", step="Published.", finished_at=self.now(), error=None,
                         **({} if cost is None else {"cost_usd": cost}))
        except Exception as exc:  # the reason is shown to the owner; never a key or private text
            reason = str(exc) if isinstance(exc, (RunRefused, PipelineFailure)) else "The analysis failed before it could be checked."
            self._save_trace(ticker)
            cost = None if spent_before is None else round(max(self.budget.spent() - spent_before, 0.0), 4)
            self._update(ticker, status="failed", step=reason, error=type(exc).__name__, finished_at=self.now(),
                         **({} if cost is None else {"cost_usd": cost}))

    def _freeze_call(self, memo: dict) -> dict:
        """Record the call as published (its rank label among the current desk, price and date) so
        later re-pricing and re-ranking never rewrite the track record."""
        try:
            others = {m["company"]: (m.get("implied_gap") if m.get("implied_gap") is not None
                                     else (None if m.get("implied_annual_return") is None else m["implied_annual_return"] - m["required_return"]))
                      for t, m in self._memos().items() if t != memo["ticker"]}
            gap = memo.get("implied_gap")
            if gap is None and memo.get("implied_annual_return") is not None:
                gap = round(memo["implied_annual_return"] - memo["required_return"], 4)
            current = {name: g for name, g in others.items() if g is not None}
            if gap is not None:
                current[memo["company"]] = gap
            place = publish.ranking(self._baseline(), current).get(memo["company"]) if current else None
            if place:
                memo = {**memo, **place}
        except Exception:
            pass
        source = (memo.get("price_source") or pricing.STORED_SOURCE)
        return {**memo, "called_on": memo.get("written_on"), "called_price": memo.get("share_price"),
                "called_price_date": memo.get("price_date"), "called_label": memo.get("label"),
                "called_conviction": memo.get("conviction"), "called_implied_annual_return": memo.get("implied_annual_return"),
                "called_price_source": source}

    def _keep_prices(self) -> None:
        """Refresh every published ticker's close once per trading day, so desk reads stay fast."""
        while True:
            try:
                self.prices.refresh(sorted(self._memo_files()))
            except Exception:
                pass
            with self._lock:
                if self._closing:
                    return
                self._wake.wait(timeout=30 * 60)
                if self._closing:
                    return

    def _work(self) -> None:
        while True:
            run = self._next()
            if run is None:
                return
            self.run_once(run)

    def close(self) -> None:
        """Stop the worker and price threads; waits up to 2 seconds for the analysis worker only."""
        with self._lock:
            self._closing = True
            self._wake.notify_all()
        if self._thread is not None:
            self._thread.join(timeout=2)


class PipelineFailure(RuntimeError):
    """A pipeline stop whose message is safe to show the owner (e.g. checks failed, budget reached)."""
