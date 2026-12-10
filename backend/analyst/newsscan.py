"""One company's news scan for the app (analyst-news-v1).

GET  /owner/v1/analyst-news?ticker=X        the latest scan, or 404
POST /owner/v1/analyst-news {"ticker", "cik"} start a scan (202), or return a fresh one (200)

A scan runs the memo pipeline's code fan-out (pipeline/fanout.py) for one company: many searches
at once, pages read, quotes kept only when found word for word, claims grouped into events with
independent publishers counted. It is stored as URLs, dates and short quotes, never page bodies
(the licensing note in docs/ANALYST-DATA-SOURCES.md). A scan less than 12 hours old is reused
without spending, and so is a memo run's own news gathering from the same window.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import threading

SCHEMA = "analyst-news-v1"
REUSE_HOURS = 12
MIN_BUDGET_USD = 1.0
MAX_EVENTS = 25
MAX_CLAIMS = 4
MAX_QUOTE = 300
TICKER = re.compile(r"[A-Z][A-Z0-9.\-]{0,9}")
CIK = re.compile(r"[0-9]{10}")
FULL_DATE = re.compile(r"\d{4}-\d{2}-\d{2}")


class ScanRefused(ValueError):
    """A scan the server will not start; the message is safe to show."""


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")


def _parse(stamp) -> datetime | None:
    try:
        return datetime.fromisoformat(str(stamp).replace("Z", "+00:00"))
    except (TypeError, ValueError):
        return None


def _short(text, limit=MAX_QUOTE):
    if not isinstance(text, str) or not text.strip():
        return None
    text = " ".join(text.split())
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def shape(ticker: str, gathered: dict, *, scanned_at: str, cost_usd) -> dict:
    """The app's object from a fan-out result. Corroborated events first, then newest."""
    events = []
    for event in gathered.get("events") or []:
        if not isinstance(event, dict) or not event.get("claim"):
            continue
        sources = [s for s in event.get("sources") or [] if isinstance(s, dict) and s.get("url")]
        publisher_of = {s["url"]: s.get("publisher") or s.get("site") for s in sources}
        publishers = []
        for s in sources:
            name = s.get("publisher") or s.get("site")
            if name and name not in publishers:
                publishers.append(name)
        claims, used = [], set()
        for q in event.get("quotes") or []:
            if isinstance(q, dict) and q.get("url") and q["url"] not in used and len(claims) < MAX_CLAIMS:
                used.add(q["url"])
                claims.append({"text": event["claim"], "quote": _short(q.get("quote")), "url": q["url"],
                               "publisher": publisher_of.get(q["url"])})
        for s in sources:
            if len(claims) >= MAX_CLAIMS:
                break
            if s["url"] not in used:
                used.add(s["url"])
                claims.append({"text": event["claim"], "quote": None, "url": s["url"], "publisher": publisher_of.get(s["url"])})
        date = str(event.get("date") or "")[:10]
        events.append({"headline": _short(event["claim"], 400), "date": date if FULL_DATE.fullmatch(date) else None,
                       "publishers": publishers, "corroborated": event.get("corroboration") == "corroborated",
                       "claims": claims})
    # Newest first, then a stable sort puts corroborated events ahead (undated events sort last within each group).
    events.sort(key=lambda e: e["date"] or "", reverse=True)
    events.sort(key=lambda e: not e["corroborated"])
    return {"schema_version": SCHEMA, "ticker": ticker, "status": "done", "scanned_at": scanned_at,
            "cost_usd": None if cost_usd is None else round(float(cost_usd), 4),
            "searches": gathered.get("queries"), "pages_read": gathered.get("pages_read"), "error": None,
            "events": events[:MAX_EVENTS]}


class NewsScanner:
    """`gather(name, ticker, cik, today)` returns a fan-out result dict; `name_of(ticker, cik)` the
    company's name for the searches. Both are injectable so tests never reach a provider."""

    def __init__(self, state_dir, *, budget=None, gather=None, name_of=None, work_dir=None, now=utc_now, threaded=True):
        self.folder = Path(state_dir) / "news"
        self.work_dir = Path(work_dir) if work_dir else Path(state_dir) / "documents" / "memos-work"
        self.budget, self.gather, self.name_of, self.now, self.threaded = budget, gather, name_of, now, threaded
        self._lock = threading.Lock()
        self._running: str | None = None
        self._recover()

    # ---- storage -------------------------------------------------------
    def _path(self, ticker: str) -> Path:
        return self.folder / f"{ticker}.json"

    def _write(self, ticker: str, scan: dict) -> None:
        from .desk import _write_json
        _write_json(self._path(ticker), scan)

    def _recover(self) -> None:
        """A scan left running by a restart is marked failed; its earlier events stay."""
        if not self.folder.is_dir():
            return
        for path in self.folder.glob("*.json"):
            try:
                scan = json.loads(path.read_text())
            except (OSError, ValueError):
                continue
            if isinstance(scan, dict) and scan.get("status") == "running":
                scan.update(status="failed", error="The server restarted during this scan. Try again.")
                self._write(path.stem, scan)

    def read(self, ticker: str):
        """The stored scan for a ticker in any status, or None; raises ValueError on a bad ticker."""
        if not TICKER.fullmatch(ticker or ""):
            raise ValueError("Invalid ticker.")
        try:
            scan = json.loads(self._path(ticker).read_text())
        except (OSError, ValueError):
            return None
        return scan if isinstance(scan, dict) else None

    def _fresh(self, scan) -> bool:
        if not scan or scan.get("status") != "done":
            return False
        when, now = _parse(scan.get("scanned_at")), _parse(self.now())
        return bool(when and now and now - when < timedelta(hours=REUSE_HOURS))

    def _from_memo_work(self, ticker: str, cik):
        """A memo run's own fan-out gathering from the last 12 hours, reused at no cost."""
        if not cik or not self.work_dir.is_dir():
            return None
        newest = max(self.work_dir.glob(f"{cik}.*.news-fanout.json"), key=lambda p: p.stat().st_mtime, default=None)
        if newest is None:
            return None
        made = datetime.fromtimestamp(newest.stat().st_mtime, timezone.utc)
        now = _parse(self.now())
        if not now or now - made >= timedelta(hours=REUSE_HOURS):
            return None
        try:
            gathered = json.loads(newest.read_text())
        except (OSError, ValueError):
            return None
        stamp = made.isoformat(timespec="seconds").replace("+00:00", "Z")
        return shape(ticker, gathered, scanned_at=stamp, cost_usd=0.0)

    # ---- scanning ------------------------------------------------------
    def start(self, ticker: str, cik) -> tuple[int, dict]:
        """(200, fresh scan) or (202, running scan). Raises ScanRefused or ValueError."""
        if not TICKER.fullmatch(ticker or "") or (cik is not None and not CIK.fullmatch(cik)):
            raise ValueError("Invalid ticker or CIK.")
        with self._lock:
            current = self.read(ticker)
            if self._running == ticker and current and current.get("status") == "running":
                return 202, current
            if self._fresh(current):
                return 200, current
            reused = self._from_memo_work(ticker, cik)
            if reused is not None:
                self._write(ticker, reused)
                return 200, reused
            if self.gather is None or self.budget is None:
                raise ScanRefused("News scans are not enabled on this server.")
            if self._running is not None:
                raise ScanRefused(f"Kea is already scanning {self._running} news. Try again in a minute.")
            remaining = self.budget.remaining()
            if remaining is None or remaining < MIN_BUDGET_USD:
                raise ScanRefused("The analysis budget is too low for a news scan. Raise the cap to scan more.")
            previous = current if current and current.get("status") == "done" else None
            running = {"schema_version": SCHEMA, "ticker": ticker, "status": "running",
                       "scanned_at": previous.get("scanned_at") if previous else None, "cost_usd": None,
                       "searches": None, "pages_read": None, "error": None,
                       "events": previous.get("events", []) if previous else []}
            self._write(ticker, running)
            self._running = ticker
        if self.threaded:
            threading.Thread(target=self._scan, args=(ticker, cik, previous), name=f"kea-news-{ticker}", daemon=True).start()
        else:
            self._scan(ticker, cik, previous)
        return 202, running

    def _scan(self, ticker: str, cik, previous) -> None:
        spent_before = self.budget.spent() if hasattr(self.budget, "spent") else None
        try:
            name = (self.name_of(ticker, cik) if self.name_of else None) or ticker
            today = (self.now() or "")[:10]
            gathered = self.gather(name, ticker, cik, today)
            if not isinstance(gathered, dict):
                raise ValueError("The news step returned nothing.")
            cost = None if spent_before is None else max(self.budget.spent() - spent_before, 0.0)
            self._write(ticker, shape(ticker, gathered, scanned_at=self.now(), cost_usd=cost))
        except Exception as exc:  # the message is shown to the owner; never a key or page text
            from .claude import BudgetExceeded
            message = str(exc) if isinstance(exc, BudgetExceeded) else "The news scan failed. Try again later."
            failed = {"schema_version": SCHEMA, "ticker": ticker, "status": "failed",
                      "scanned_at": previous.get("scanned_at") if previous else None,
                      "cost_usd": None if spent_before is None else round(max(self.budget.spent() - spent_before, 0.0), 4),
                      "searches": None, "pages_read": None, "error": message,
                      "events": previous.get("events", []) if previous else []}
            self._write(ticker, failed)
        finally:
            with self._lock:
                self._running = None


def company_name(ticker: str, cik, *, desk=None, evidence_dir=None) -> str | None:
    """The company's name for searches: a published memo's, then the frozen evidence file's, then
    the built-in directory's. None leaves the ticker as the search name."""
    if desk is not None:
        try:
            memo = desk.memo(ticker)
        except ValueError:
            memo = None
        if memo and memo.get("company"):
            return memo["company"]
    if evidence_dir is not None and cik:
        try:
            company = json.loads((Path(evidence_dir) / f"{cik}.json").read_text())["company"]
            if company.get("ticker") == ticker and company.get("short_name"):
                return company["short_name"]
        except (OSError, ValueError, KeyError, TypeError):
            pass
    try:
        from ..research_api import COMPANY_BY_SYMBOL
        known = COMPANY_BY_SYMBOL.get(ticker)
        if known and (cik is None or known.get("cik") == cik):
            return known.get("name")
    except Exception:
        pass
    return None
