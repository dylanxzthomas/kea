"""Retain new SEC filings for listings the owner explicitly follows.

Design: docs/design/monitoring-and-alerts.md
"""

from contextlib import closing
from datetime import timedelta
import json
import os
from pathlib import Path
import re
import sqlite3
from uuid import uuid4

from .earnings_headline import LISTED_EARNINGS_ISSUERS
from .owner_earnings_archive import _item, _valid_item, read_earnings_exhibit, resolve_earnings_exhibit
from .owner_listings import ListingNotFound, _clock
from .research_api import ResearchError, utc_now
from .source_documents import FilingIdentity


LISTING_WATCH_ROUTE = "/owner/v1/listing-watch"
LISTING_WATCH_BATCH_ROUTE = "/owner/v1/listing-watch/batch"
MAX_FOLLOWS = 20
POLL_INTERVAL = timedelta(minutes=30)
_RETRY_INTERVAL = timedelta(minutes=5)
_MAX_FILINGS = 12
_EXHIBIT_RETRY = timedelta(days=1)
_EXHIBIT_CHECK = "_earnings_index_checked_at"
_MANAGEMENT_CHECK = "_management_checked_at"
_PREVIEW_CHECK = "_financial_preview_checked_at"
_PREVIEW = "_financial_preview"
_EARNINGS_RELEASE = "_verified_earnings_release"
_PREVIEW_RETRY = timedelta(hours=2)
_PRIVATE_FILING_FIELDS = {_EXHIBIT_CHECK, _MANAGEMENT_CHECK, _PREVIEW_CHECK, _PREVIEW, _EARNINGS_RELEASE}
_STATEMENT_FORMS = {"10-K", "10-K/A", "10-Q", "10-Q/A", "20-F", "20-F/A", "40-F", "40-F/A"}
_MANAGEMENT_FORMS = {"10-K", "10-Q"}


class ListingWatchFull(ValueError):
    """Remove a followed listing before enrolling another one."""


class OwnerListingWatch:
    """SQLite-backed watch of up to MAX_FOLLOWS (20) SEC listings the owner follows.

    tick() polls one due listing at a time (every 30 minutes, 5 minutes after a
    failure) and retains its recent filings; optional collaborators add
    statement previews, report passages, management context and insider data.
    """
    def __init__(self, path, listings, *, documents=None, management=None, read_management=None, insider=None,
                 financial_preview=None, now=utc_now):
        self.path, self.listings, self.documents, self.now = Path(path), listings, documents, now
        self.management = management
        self.read_management = read_management
        self.insider = insider
        self.financial_preview = financial_preview

    def _connect(self, *, create=False):
        if create:
            try:
                descriptor = os.open(self.path, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            except FileExistsError:
                pass
            else:
                os.close(descriptor)
        connection = sqlite3.connect(self.path.resolve().as_uri() + "?mode=rw", uri=True, timeout=2)
        try:
            connection.execute("""
                CREATE TABLE IF NOT EXISTS followed_listing (
                    symbol TEXT NOT NULL, cik TEXT NOT NULL, exchange TEXT NOT NULL, name TEXT NOT NULL,
                    enrollment TEXT NOT NULL, followed_at TEXT NOT NULL, observed_at TEXT,
                    state TEXT NOT NULL DEFAULT 'starting', next_check TEXT NOT NULL DEFAULT '',
                    filings TEXT NOT NULL DEFAULT '[]',
                    PRIMARY KEY (symbol, cik, exchange)
                )
            """)
        except sqlite3.Error:
            connection.close()
            raise
        return connection

    @staticmethod
    def _key(body):
        if (type(body) is not dict or set(body) != {"symbol", "cik", "exchange", "followed"}
                or type(body["followed"]) is not bool):
            raise ValueError("Choose whether to follow an exact listing.")
        symbol, cik, exchange = (body[key] for key in ("symbol", "cik", "exchange"))
        if (not all(isinstance(value, str) for value in (symbol, cik, exchange))
                or re.fullmatch(r"[A-Z0-9][A-Z0-9.-]{0,19}", symbol, re.ASCII) is None
                or re.fullmatch(r"[0-9]{10}", cik, re.ASCII) is None or int(cik) == 0
                or exchange not in {"NYSE", "Nasdaq", "NYSE American"}):
            raise ValueError("Choose an exact SEC listing.")
        return symbol, cik, exchange

    def set_followed(self, body):
        """Follow or unfollow one confirmed listing and return the new snapshot.

        Raises ListingWatchFull when following would exceed MAX_FOLLOWS.
        """
        identity = self._key(body)
        if body["followed"]:
            listing = self.listings.confirmed_listing(*identity)
            self._add_confirmed([(identity, listing["name"])])
        elif self.path.exists():
            with closing(self._connect()) as database, database:
                database.execute("DELETE FROM followed_listing WHERE symbol=? AND cik=? AND exchange=?", identity)
        return self.snapshot()

    def follow_batch(self, body):
        """Follow up to MAX_FOLLOWS listings at once ({'listings': [{symbol, cik, exchange}]}); return the new snapshot."""
        if (type(body) is not dict or set(body) != {"listings"} or type(body["listings"]) is not list
                or not 1 <= len(body["listings"]) <= MAX_FOLLOWS):
            raise ValueError("Select up to the watch's existing limit of exact listings.")
        identities = []
        for row in body["listings"]:
            if type(row) is not dict or set(row) != {"symbol", "cik", "exchange"}:
                raise ValueError("A listing batch contains only its SEC identity.")
            identities.append(self._key({**row, "followed": True}))
        if len(set(identities)) != len(identities):
            raise ValueError("Select each exact listing once.")
        confirmed = [(identity, self.listings.confirmed_listing(*identity)["name"]) for identity in identities]
        self._add_confirmed(confirmed)
        return self.snapshot()

    def _add_confirmed(self, confirmed):
        with closing(self._connect(create=True)) as database, database:
            database.execute("BEGIN IMMEDIATE")
            present = set(database.execute("SELECT symbol,cik,exchange FROM followed_listing"))
            new = [(identity, name) for identity, name in confirmed if identity not in present]
            if len(present) + len(new) > MAX_FOLLOWS:
                raise ListingWatchFull("The listing watch is full.")
            if new:
                enrolled_at = self.now()
                database.executemany("INSERT INTO followed_listing (symbol,cik,exchange,name,enrollment,followed_at) VALUES (?,?,?,?,?,?)",
                                     [(*identity, name, uuid4().hex, enrolled_at) for identity, name in new])

    def snapshot(self):
        """Return the sec-listing-watch-v1 payload: each followed listing, its status and retained filings.

        Adds a statement preview, management context and the latest earnings
        release where available. Private bookkeeping fields are stripped.
        """
        results = []
        if self.path.exists():
            with closing(self._connect()) as database:
                rows = database.execute("""
                    SELECT symbol,cik,exchange,name,followed_at,observed_at,state,filings FROM followed_listing
                    ORDER BY symbol,exchange,cik LIMIT ?
                """, (MAX_FOLLOWS,)).fetchall()
            for symbol, cik, exchange, name, followed, checked, state, filings in rows:
                retained = json.loads(filings)
                newest = next((item for item in retained if item["form"] in _STATEMENT_FORMS), {})
                result = {"listing": {"symbol": symbol, "cik": cik, "exchange": exchange, "name": name},
                          "followed_at": followed, "filings_retrieved_at": checked, "status": state,
                          "filings": [{key: value for key, value in item.items() if key not in _PRIVATE_FILING_FIELDS}
                                      for item in retained]}
                if _PREVIEW in newest:
                    result["statement_preview"] = newest[_PREVIEW]
                if (state != "unconfirmed" and checked is not None and self.read_management is not None
                        and newest.get("form") in _MANAGEMENT_FORMS):
                    original = {key: value for key, value in newest.items() if key not in _PRIVATE_FILING_FIELDS}
                    if (management := self.read_management(cik, original)) is not None:
                        result["management_context"] = management
                release = self._latest_earnings(symbol, cik, exchange, retained)
                if release is not None:
                    result["earnings_release"] = release
                results.append(result)
        return {"schema_version": "sec-listing-watch-v1", "results": results}

    @staticmethod
    def _retain_filings(previous, filings):
        retained = {item["accession"]: item for item in json.loads(previous)}
        for item in filings:
            earlier = retained.get(item["accession"], {})
            if {key: val for key, val in earlier.items()
                    if key not in _PRIVATE_FILING_FIELDS | {"earnings_exhibit_url"}} != item:
                retained[item["accession"]] = dict(item)
        return sorted(retained.values(), key=lambda item: (item["filed_at"], item["accession"]), reverse=True)[:_MAX_FILINGS]

    def _latest_earnings(self, symbol, cik, exchange, filings):
        if LISTED_EARNINGS_ISSUERS.get(symbol) != (cik, exchange):
            return None
        now = _clock(self.now())
        releases = []
        for filing in filings:
            release = filing.get(_EARNINGS_RELEASE)
            if release is None:
                continue
            try:
                if (_valid_item(release, cik, now) and release["source_url"] == filing["document_url"]
                        and release["event_id"] == f"sec:{cik}:{filing['accession']}" and release["published_at"] == filing["filed_at"]
                        and release["reported_revenue"]["exhibit_url"] == filing.get("earnings_exhibit_url")):
                    releases.append(release)
            except (KeyError, TypeError, ValueError):
                continue
        return max(releases, key=lambda item: (item["reported_revenue"]["current"]["period_end"], item["published_at"]), default=None)

    def _read_earnings_exhibit(self, symbol, cik, candidate, *, verify_figures):
        try:
            filename = candidate["document_url"].rsplit("/", 1)[-1]
            filing = FilingIdentity(cik, candidate["accession"], candidate["form"], filename, candidate["filed_at"])
            if candidate["document_url"] == filing.document_url(filename):
                exhibit = resolve_earnings_exhibit(filing, self.documents)
                if exhibit is not None and exhibit.source_url != candidate["document_url"]:
                    candidate["earnings_exhibit_url"] = exhibit.source_url
                    if verify_figures:
                        report = read_earnings_exhibit(exhibit, self.documents)
                        if report is not None:
                            release = _item(symbol, filing, report)
                            if _valid_item(release, cik, _clock(self.now())):
                                candidate[_EARNINGS_RELEASE] = release
        except (ResearchError, OSError, ValueError, RecursionError):
            pass

    def _enrich_report(self, symbol, cik, exchange, filings):
        """One optional original report per poll, after persisting the filing list."""
        attempt = self.now()
        earliest = _clock(attempt) - _EXHIBIT_RETRY
        supports_figures = LISTED_EARNINGS_ISSUERS.get(symbol) == (cik, exchange)
        for item in filings:
            if (item["form"] == "8-K" and item.get("notice_kind") == "earnings_release"
                    and ("earnings_exhibit_url" not in item or (supports_figures and _EARNINGS_RELEASE not in item))
                    and (_EXHIBIT_CHECK not in item or _clock(item[_EXHIBIT_CHECK]) <= earliest)):
                item[_EXHIBIT_CHECK] = attempt
                self._read_earnings_exhibit(symbol, cik, item, verify_figures=supports_figures)
                return True
            if (self.management is not None and item["form"] in _MANAGEMENT_FORMS
                    and (_MANAGEMENT_CHECK not in item or _clock(item[_MANAGEMENT_CHECK]) <= earliest)):
                item[_MANAGEMENT_CHECK] = attempt
                try:
                    filing = {key: value for key, value in item.items() if key not in _PRIVATE_FILING_FIELDS}
                    self.management(cik, filing, self.documents)
                except (ResearchError, OSError, ValueError, RecursionError):
                    pass
                return True
        return False

    def _enrich_preview(self, symbol, cik, exchange, filings):
        if self.financial_preview is None:
            return False
        filing = next((item for item in filings if item["form"] in _STATEMENT_FORMS), None)
        moment = self.now()
        if (filing is None or _PREVIEW in filing or (_PREVIEW_CHECK in filing and
                _clock(moment) - _clock(filing[_PREVIEW_CHECK]) < _PREVIEW_RETRY)):
            return False
        filing[_PREVIEW_CHECK] = moment
        try:
            preview = self.financial_preview(symbol, cik, exchange, filing)
            if preview is not None:
                filing[_PREVIEW] = preview
        except (ResearchError, OSError, ValueError, sqlite3.Error, RecursionError):
            pass
        return True

    def tick(self):
        """Poll at most one due listing, outside any database transaction."""
        if not self.path.exists():
            return
        with closing(self._connect()) as database:
            due = database.execute("""
                SELECT symbol,cik,exchange,enrollment,followed_at,observed_at,filings FROM followed_listing
                WHERE next_check <= ? ORDER BY next_check,followed_at,symbol LIMIT 1
            """, (self.now(),)).fetchone()
        if due is None:
            return
        symbol, cik, exchange, enrollment, followed, checked, previous = due
        recent = None
        try:
            received, filings = self.listings.watched_filings(symbol, cik, exchange)
        except ListingNotFound:
            state, interval = "unconfirmed", POLL_INTERVAL
        except (ResearchError, OSError, ValueError, RecursionError):
            state, interval = "unavailable", _RETRY_INTERVAL
        else:
            if _clock(checked or followed) <= _clock(received) <= _clock(self.now()):
                recent = self._retain_filings(previous, filings)
                checked = received
                previous = json.dumps(recent, separators=(",", ":"))
                state, interval = "watching", POLL_INTERVAL
            else:
                state, interval = "unavailable", _RETRY_INTERVAL
        next_check = (_clock(self.now()) + interval).isoformat(timespec="seconds").replace("+00:00", "Z")
        with closing(self._connect()) as database, database:
            written = database.execute("""
                UPDATE followed_listing SET observed_at=?,state=?,next_check=?,filings=?
                WHERE symbol=? AND cik=? AND exchange=? AND enrollment=?
            """, (checked, state, next_check, previous, symbol, cik, exchange, enrollment)).rowcount
        if not written or recent is None:
            return
        preview_changed = self._enrich_preview(symbol, cik, exchange, recent)
        document_changed = self.documents is not None and self._enrich_report(symbol, cik, exchange, recent)
        if preview_changed or document_changed:
            with closing(self._connect()) as database, database:
                database.execute("""
                    UPDATE followed_listing SET filings=?
                    WHERE symbol=? AND cik=? AND exchange=? AND enrollment=? AND observed_at=? AND filings=?
                """, (json.dumps(recent, separators=(",", ":")), symbol, cik, exchange, enrollment, checked, previous))
        elif self.insider is not None:
            try:
                self.insider(symbol, cik, exchange)
            except (ResearchError, OSError, ValueError, sqlite3.Error, RecursionError):
                pass
