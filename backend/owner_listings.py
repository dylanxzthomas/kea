"""Read-only company discovery and issuer records from the SEC's public stock listing data.

Design: docs/design/data-sources.md
"""
from collections import Counter, OrderedDict
from datetime import date, datetime, timedelta, timezone
from decimal import Decimal, DecimalException
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import sqlite3
import tempfile
import threading

from .analyst.filing_evidence import filing_evidence
from .earnings_headline import LISTED_EARNINGS_ISSUERS
from .financial_history import (DEEP_QUARTERLY_LIMIT, EXTENDED_ANNUAL_LIMIT, METRICS, SUPPLEMENTAL_METRICS,
                                _balance_sheets, _cash_flow_statements, _filed_comparison,
                                _metric_history, _point, issuer_revenue_evidence, metric_concepts, statement_currency)
from .insider_history import InsiderHistory
from .market_history import SEC_FACTS_BASE
from .owner_business import ListedBusinessSources
from .owner_industry import SECIndustryIndex, industry_metadata
from .owner_insider_recent import refresh_recent_insider
from .owner_report_context import ListedReportContext
from .owner_stock_screen import read_reported_screen
from .owner_trailing_financials import trailing_financials
from .owner_valuation_reference import valuation_reference
from .research_api import (
    MAX_COMPANY_FACTS_BYTES, MAX_LISTING_SUBMISSIONS_BYTES, ResearchError, SECNotFound,
    filing_url, sec_current_report_notice, utc_now, validate_user_agent, valid_filing_date,
)
from .source_documents import FilingIdentity


SEARCH_ROUTE = "/owner/v1/listings"
DETAIL_ROUTE = "/owner/v1/listing"
EARNINGS_ARCHIVE_ROUTE = "/owner/v1/listed-earnings"
LISTING_REPORT_ROUTE = "/owner/v1/listing-report"
HOLDINGS_FILINGS_ROUTE = "/owner/v1/holdings-filings"
LISTINGS_SOURCE = "https://www.sec.gov/files/company_tickers_exchange.json"
_LISTING_LIMIT = 12
_HOLDINGS_LIMIT = 10
_CATALOG_BYTES = 1_200_000
_CATALOG_TTL = timedelta(days=1)
_FACTS_TTL = timedelta(days=1)
_QUERY_LENGTH = 96
_EXCHANGES = {"NYSE", "Nasdaq", "NYSE American"}
_SYMBOL = re.compile(r"[A-Z0-9][A-Z0-9.-]{0,19}\Z", re.ASCII)
_CIK = re.compile(r"[0-9]{10}\Z", re.ASCII)
_ACCESSION = re.compile(r"[0-9]{10}-[0-9]{2}-[0-9]{6}\Z", re.ASCII)
_FORMS = {"10-K", "10-K/A", "10-Q", "10-Q/A", "20-F", "20-F/A", "40-F", "40-F/A", "6-K", "6-K/A", "8-K", "8-K/A"}
_REPORT_FORMS = _FORMS - {"6-K", "6-K/A", "8-K", "8-K/A"}
_BUSINESS_REPORTS = {"10-K", "20-F", "40-F"}
_SEARCH_SECONDS = 8
_DETAIL_SECONDS = 12
_MANAGEMENT_MIN_SECONDS = 2
_MANAGEMENT_MAX_SECONDS = 8
_MANAGEMENT_RETRY_SECONDS = 120
_MANAGEMENT_RECENT_LIMIT = 64
_FIELDS = ("cik", "name", "ticker", "exchange")
_ISSUER_METRICS = (*METRICS, next(metric for metric in SUPPLEMENTAL_METRICS if metric.identifier == "diluted_eps"))


class ListingNotFound(ValueError):
    """The current SEC catalog did not confirm the requested listing identity."""


def _clock(value):
    if not isinstance(value, str) or len(value) > 40:
        raise ValueError("Invalid source clock.")
    result = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if result.tzinfo is None:
        raise ValueError("Source clock must carry a time zone.")
    return result.astimezone(timezone.utc)


def _issuer_cik(value):
    if type(value) is int and 0 < value <= 9_999_999_999:
        return str(value).zfill(10)
    if isinstance(value, str) and re.fullmatch(r"[0-9]{1,10}", value, re.ASCII) and int(value) > 0:
        return value.zfill(10)
    return None


def listing_search_response(listings=(), captured_at=None):
    """Build the `sec-listing-search-v1` receipt; status is `unavailable` when no catalog time is given."""
    return {"schema_version": "sec-listing-search-v1",
            "status": "available" if captured_at is not None else "unavailable",
            "retrieved_at": captured_at, "listings": list(listings)}


def holding_queries(values):
    """Parse 1-10 `TICKER@Exchange` strings into `(symbol, exchange)` pairs.

    Raises ValueError for bad syntax, unknown exchanges or duplicates (`.` and `-` in
    tickers are treated as the same).
    """
    if not 1 <= len(values) <= _HOLDINGS_LIMIT:
        raise ValueError("Select up to ten exact held listings.")
    identities = []
    for value in values:
        symbol, delimiter, exchange = value.partition("@")
        if not delimiter or _SYMBOL.fullmatch(symbol) is None or exchange not in _EXCHANGES:
            raise ValueError("Held listings require a ticker and exchange.")
        identities.append((symbol, exchange))
    if len({(symbol.replace(".", "-"), exchange) for symbol, exchange in identities}) != len(identities):
        raise ValueError("Duplicate held listing.")
    return identities


def holdings_response(identities):
    """Build a `sec-holdings-filings-v1` receipt with every holding initially `unavailable`."""
    return {"schema_version": "sec-holdings-filings-v1", "results": [
        {"requested_symbol": symbol, "exchange": exchange, "status": "unavailable", "listing": None,
         "filings_retrieved_at": None, "filings": []}
        for symbol, exchange in identities
    ]}


def _catalog(payload):
    """Parse SEC company_tickers_exchange.json into `{(symbol, cik, exchange): listing}` for NYSE/Nasdaq/NYSE American."""
    fields = payload.get("fields")
    rows = payload.get("data")
    if (type(fields) is not list or len(fields) != len(_FIELDS) or any(field not in fields for field in _FIELDS)
            or type(rows) is not list or not 0 < len(rows) <= 25_000):
        raise ValueError("Unexpected SEC listing catalog.")
    indexes = [fields.index(key) for key in _FIELDS]
    listings = {}
    for row in rows:
        if type(row) is not list or len(row) != len(_FIELDS):
            raise ValueError("Malformed SEC listing catalog row.")
        issuer, name, symbol, exchange = (row[index] for index in indexes)
        if not isinstance(exchange, str) or exchange not in _EXCHANGES:
            continue
        cik = _issuer_cik(issuer)
        if (cik is None or not isinstance(symbol, str) or not _SYMBOL.fullmatch(symbol)
                or not isinstance(name, str) or not 0 < len(name) <= 200 or not name.isprintable() or not name.strip()):
            continue
        key = (symbol, cik, exchange)
        listings.setdefault(key, {"symbol": symbol, "cik": cik, "name": " ".join(name.split()), "exchange": exchange})
    if not listings:
        raise ValueError("No verifiable U.S. exchange listings in catalog.")
    return listings


def _search(listings, query):
    """Rank listings: exact ticker, ticker prefix, name prefix, then all name tokens; top 12."""
    text = " ".join(query.casefold().split())
    ticker = text.replace(".", "-")
    ranked = []
    for listing in listings.values():
        name = listing["name"].casefold()
        symbol = listing["symbol"].casefold().replace(".", "-")
        if ticker == symbol:
            rank = 0
        elif symbol.startswith(ticker):
            rank = 1
        elif name.startswith(text):
            rank = 2
        elif all(token in name for token in text.split()):
            rank = 3
        else:
            continue
        ranked.append(((rank, len(symbol), symbol, name, listing["cik"], listing["exchange"]), listing))
    return [listing for _, listing in sorted(ranked)[:_LISTING_LIMIT]]


def _filed_records(listing, snapshot):
    """Return the issuer's recent periodic/current-report filings, newest first.

    Raises ListingNotFound if the submissions no longer list this ticker. Filings dated
    after the snapshot and accessions reported with conflicting details are dropped.
    """
    payload = snapshot.payload
    tickers = payload.get("tickers")
    if (_issuer_cik(payload.get("cik")) != listing["cik"] or type(tickers) is not list
            or listing["symbol"].replace(".", "-") not in {
                ticker.replace(".", "-") for ticker in tickers if isinstance(ticker, str)
            }):
        raise ListingNotFound("SEC submissions no longer match this listing.")
    annual_recent = payload.get("filings")
    recent = annual_recent.get("recent") if isinstance(annual_recent, dict) else None
    names = ("accessionNumber", "form", "filingDate", "primaryDocument")
    columns = [recent.get(key) for key in names] if isinstance(recent, dict) else []
    if not columns or any(type(col) is not list for col in columns):
        raise ValueError("SEC filing rows are missing.")
    if len(columns[0]) > 50_000 or any(len(col) != len(columns[0]) for col in columns):
        raise ValueError("SEC filing rows are malformed.")
    filed_through = _clock(snapshot.retrieved_at).date().isoformat()
    item_codes = recent.get("items")
    if not isinstance(item_codes, list) or len(item_codes) != len(columns[0]):
        item_codes = None
    records, ambiguous = {}, set()
    for index, (accession, form, filed_at, filename) in enumerate(zip(*columns, strict=True)):
        if not isinstance(form, str) or form not in _FORMS or not valid_filing_date(filed_at) or filed_at > filed_through:
            continue
        try:
            document_url = filing_url(listing["cik"], accession, filename)
        except (ResearchError, TypeError):
            continue
        filing = {"form": form, "accession": accession, "filed_at": filed_at, "document_url": document_url}
        if item_codes is not None and form in {"8-K", "8-K/A"} and (notice := sec_current_report_notice(item_codes[index])):
            filing["notice_kind"] = notice
        if accession in records and records[accession] != filing:
            ambiguous.add(accession)
        records.setdefault(accession, filing)
    return sorted((row for key, row in records.items() if key not in ambiguous),
                  key=lambda row: (row["filed_at"], row["accession"]), reverse=True)


def _profile_text(value, limit):
    if isinstance(value, str) and len(value) <= limit and value.isprintable():
        return " ".join(value.split()) or None
    return None


def _name_day(value, checked_through):
    if isinstance(value, str):
        if valid_filing_date(value):
            return value if value <= checked_through else None
        try:
            _clock(value)
        except ValueError:
            return None
        if value[10:11] == "T" and valid_filing_date(value[:10]) and value[:10] <= checked_through:
            return value[:10]
    return None


def _company_profile(snapshot, filings):
    data = snapshot.payload
    industry = industry_metadata(data)
    business_report = next((row for row in filings if row["form"] in _BUSINESS_REPORTS), None)
    checked_through = _clock(snapshot.retrieved_at).date().isoformat()
    raw_names = data.get("formerNames")
    names = set()
    if type(raw_names) is list and len(raw_names) <= 2000:
        for row in raw_names:
            if not isinstance(row, dict) or (name := _profile_text(row.get("name"), 200)) is None:
                continue
            start = _name_day(row.get("from"), checked_through)
            end = _name_day(row.get("to"), checked_through)
            if start is None or end is None or start <= end:
                names.add((name, start, end))
    top = sorted(names, key=lambda row: (row[2] or row[1] or "", row[1] or "", row[2] or "", row[0]), reverse=True)[:8]
    return {"industry": industry, "former_names": [{"name": name, "from": start, "to": end} for name, start, end in top],
            "business_report": business_report}


def _collect_changes(groups, projection, facts, cik, as_of):
    taxonomy, concept, unit = (projection[key] for key in ("taxonomy", "concept", "unit"))
    rows = facts[taxonomy][concept]["units"][unit]
    for scope in groups:
        if not projection[scope]:
            continue
        current = projection[scope][0]
        previous = _filed_comparison(current, rows, scope, cik, as_of)
        if previous is None:
            continue
        identity = (current["period_end"], current["period_start"], current["filed_at"], current["accession"],
                    previous["period_end"], previous["period_start"])
        comparison = groups[scope].setdefault(identity, {
            "period_end": current["period_end"], "period_start": current["period_start"],
            "previous_end": previous["period_end"], "previous_start": previous["period_start"],
            "filed_at": current["filed_at"], "accession": current["accession"], "form": current["form"],
            "filing_url": current["filing_url"], "metrics": [],
        })
        comparison["metrics"].append({
            **{key: projection[key] for key in ("id", "label", "unit", "accounting_basis")},
            **issuer_revenue_evidence(cik, projection["id"]),
            "current": current["value"], "previous": previous["value"],
        })


def _issuer_financials(listing, payload, captured_at, *, compared_accession=None, extended=False, as_reported=False):
    """Project SEC company facts into annual/quarterly metric points, statements and reported changes.

    `extended` raises the history depth; `as_reported` keeps the filing's own currency
    (otherwise only USD metrics are kept); `compared_accession` restricts the output
    to the period-over-period comparison filed in that one accession.
    """
    if _issuer_cik(payload.get("cik")) != listing["cik"] or not isinstance(payload.get("facts"), dict):
        raise ValueError("SEC facts do not match the selected issuer.")
    facts = payload["facts"]
    cik = listing["cik"]
    as_of = captured_at[:10]
    result = _empty_financial_fields(captured_at)
    currency = statement_currency(facts, cik, as_of, accession=compared_accession) if as_reported else None
    if as_reported and currency is None:
        return result
    annual_limit = EXTENDED_ANNUAL_LIMIT if extended else 5
    quarter_limit = DEEP_QUARTERLY_LIMIT if extended else 12
    changes = {"annual": {}, "quarterly": {}}
    for metric in _ISSUER_METRICS:
        projection = _metric_history(metric, facts, cik, as_of, accession=compared_accession, currency=currency)
        if projection["unit"] is None or (not as_reported and projection["unit"] not in {"USD", "USD/shares"}):
            continue
        info = ({key: projection[key] for key in ("id", "label", "unit", "accounting_basis")}
                | issuer_revenue_evidence(cik, projection["id"]))
        if projection["annual"] and compared_accession is None:
            result["annual_metrics"].append(info | {"points": projection["annual"][:annual_limit]})
        if projection["quarterly"] and compared_accession is None:
            result["quarterly_metrics"].append(info | {"points": projection["quarterly"][:quarter_limit]})
        _collect_changes(changes, projection, facts, cik, as_of)
    if compared_accession is None:
        for key, statements in (("balance_sheets", _balance_sheets(facts, cik, as_of, currency=currency)),
                                ("cash_flow_statements", _cash_flow_statements(facts, cik, as_of, currency=currency))):
            if any(statements.values()):
                result[key] = {"annual": statements["annual"][:5], "quarterly": statements["quarterly"][:12]}
    if any(changes.values()):
        result["reported_changes"] = {scope: groups[max(groups)] for scope, groups in changes.items() if groups}
    return result


def _empty_financial_fields(retrieved_at=None):
    return {"annual_metrics": [], "quarterly_metrics": [], "financials_retrieved_at": retrieved_at}


class OwnerSECListings:
    """Owner routes over the SEC listing catalog: search, issuer detail, reports, screens and holdings.

    The catalog is cached in memory and on disk for one day; company facts are read
    from the history archive when under a day old, otherwise re-downloaded and indexed.
    """

    def __init__(self, sec_client, *, now=utc_now, history_archive=None, earnings_archive=None, report_documents=None):
        self._sec = sec_client
        self._now = now
        self._history_archive = history_archive
        self._earnings_archive = earnings_archive
        self._industry_index = None if history_archive is None else SECIndustryIndex(history_archive.database)
        self._catalog_path = Path(sec_client.cache_dir) / "sec-listings.json"
        self._business = ListedBusinessSources(sec_client.cache_dir)
        self._management = ListedReportContext(sec_client.cache_dir)
        self._report_documents = report_documents
        self._report_attempts = OrderedDict()
        self._report_attempt_lock = threading.Lock()
        self._insider = InsiderHistory(Path(sec_client.cache_dir) / "insider-history.sqlite3")
        self._lock = threading.Lock()
        self._cached = None

    def _download(self, url, deadline, size):
        self._sec.user_agent = validate_user_agent(self._sec.user_agent)
        raw = self._sec.fetcher(url, deadline=deadline, maximum_bytes=size)
        if type(raw) is not bytes or len(raw) > size:
            raise ValueError("SEC response exceeded the bound.")
        return raw

    def _stored(self, now):
        try:
            with self._catalog_path.open("rb") as stream:
                raw = stream.read(_CATALOG_BYTES + 1)
            if len(raw) > _CATALOG_BYTES:
                return None
            envelope = json.loads(raw)
            captured = envelope["retrieved_at"]
            if _clock(captured) > now:
                return None
            return captured, _catalog(envelope["payload"])
        except (OSError, ValueError, TypeError, KeyError, AttributeError, RecursionError):
            return None

    def _store(self, captured_at, payload):
        path = self._catalog_path
        stage = None
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as file:
                stage = Path(file.name)
                json.dump({"retrieved_at": captured_at, "payload": payload}, file, ensure_ascii=False, separators=(",", ":"))
            stage.replace(path)
        except OSError:
            pass
        finally:
            if stage is not None:
                try:
                    stage.unlink(missing_ok=True)
                except OSError:
                    pass

    def _current(self, deadline):
        """Return `(captured_at, listings)` from memory, disk or the SEC, refreshing after one day.

        On a failed refresh the stale catalog (or None) is returned rather than raising.
        """
        now = _clock(self._now())
        cached = self._cached
        if cached is not None and now - _clock(cached[0]) <= _CATALOG_TTL:
            return cached
        if not self._lock.acquire(timeout=max(0, deadline - self._sec.monotonic())):
            return cached
        try:
            cached = self._cached or self._stored(now)
            if cached is not None and now - _clock(cached[0]) <= _CATALOG_TTL:
                self._cached = cached
                return cached
            try:
                payload = json.loads(self._download(LISTINGS_SOURCE, deadline, _CATALOG_BYTES))
                captured_at = self._now()
                cached = (captured_at, _catalog(payload))
                self._cached = cached
                self._store(captured_at, payload)
            except (ResearchError, OSError, ValueError, AttributeError, RecursionError):
                pass
            return cached
        finally:
            self._lock.release()

    def search(self, query):
        """Search the catalog by ticker or company name (query up to 96 printable chars)."""
        if (not isinstance(query, str) or not 0 < len(query) <= _QUERY_LENGTH or not query.strip()
                or not query.isprintable() or not any(ch.isalnum() for ch in query)):
            raise ValueError("Choose a ticker or company name.")
        catalog = self._current(self._sec.monotonic() + _SEARCH_SECONDS)
        if catalog is None:
            return listing_search_response()
        captured_at, listings = catalog
        return listing_search_response(_search(listings, query), captured_at=captured_at)

    def stock_screen(self, metric, period, *, expanded=False, criteria=None, industry_code=None):
        """Run a reported-figures screen over archived history; raises ResearchError without catalog or archive."""
        catalog = self._current(self._sec.monotonic() + _SEARCH_SECONDS)
        if catalog is None or self._history_archive is None:
            raise ResearchError("The reported screen cannot verify SEC listings and history.")
        return read_reported_screen(self._history_archive, catalog, metric=metric, period=period, now=self._now(),
                                    expanded=expanded, criteria=criteria, industry_code=industry_code)

    def stock_screen_industries(self):
        catalog = self._current(self._sec.monotonic() + _SEARCH_SECONDS)
        if catalog is None or self._industry_index is None:
            raise ResearchError("SEC industry coverage is temporarily unavailable.")
        return self._industry_index.screen_options(catalog[1], now=self._now())

    def dcf_reference(self, company):
        return valuation_reference(self._history_archive, company, now=self._now())

    def industry_peers(self, symbol, cik, exchange):
        """Return same-industry peers for a confirmed listing from the SEC industry index."""
        deadline = self._sec.monotonic() + _SEARCH_SECONDS
        current = self._current(deadline)
        if current is None or self._industry_index is None:
            raise ResearchError("Industry suggestions are temporarily unavailable.")
        _, catalog = current
        listing = self._confirmed(symbol, cik, exchange, deadline)
        return self._industry_index.peers(listing, catalog, now=self._now())

    def trailing_financials(self, company):
        return trailing_financials(self._history_archive, company, now=self._now())

    def analyst_evidence(self, symbol, cik, exchange, *, retained_snapshot=None):
        """Bundle filed financials, archived earnings releases and insider history for the analyst.

        Status is `newer_archived_earnings` when an archived release covers a later period
        than the latest filed report, `available` when filings exist, else `unavailable`.
        """
        listing = self.confirmed_listing(symbol, cik, exchange)
        now = self._now()
        financials = filing_evidence(self._history_archive, cik, now=now, retained_snapshot=retained_snapshot)
        releases = [] if self._earnings_archive is None else self._earnings_archive.history(cik)
        series = []
        for item in releases:
            revenue = item["reported_revenue"]
            series.append({
                "period_end": revenue["current"]["period_end"], "published_at": item["published_at"],
                "source_url": revenue["exhibit_url"], "event_id": item["event_id"], "reported_revenue": revenue,
                **{field: item[field] for field in ("reported_eps", "reported_operating_income") if field in item},
            })
        earnings = series[0] if series else None
        status = "unavailable"
        if financials:
            status = ("newer_archived_earnings" if earnings and earnings["period_end"] > financials["latest_report"]["period_end"]
                      else "available")
        insider = self._insider.read(listing)
        return {"schema_version": "sec-listing-analyst-evidence-v1", "listing": listing, "as_of": now,
                "status": status, "financials": financials, "latest_archived_earnings": earnings,
                "archived_earnings_history": series, "insider_history": insider}

    def _reported_financial_fields(self, listing, deadline, *, compared_accession=None, extended=False, as_reported=False,
                                   refresh_missing_comparison=False):
        """Return financial fields from the archived company-facts snapshot or a fresh SEC download.

        Uses the archive when its hash checks out and it is under one day old (and, if
        `refresh_missing_comparison`, already has a comparison). Failures fall back to the
        archived result or empty fields; never raises for source errors.
        """
        cik = listing["cik"]
        now = self._now()
        url = f"{SEC_FACTS_BASE}{cik}.json"
        previous = None
        if self._history_archive is not None and (snapshot := self._history_archive.latest_snapshot(cik, now)) is not None:
            header, raw = snapshot
            if (header["source_url"] == url and 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES
                    and sha256(raw).hexdigest() == header["raw_sha256"]):
                try:
                    captured_at = header["retrieved_at"]
                    previous = _issuer_financials(listing, json.loads(raw, parse_float=Decimal), captured_at,
                                                  compared_accession=compared_accession, extended=extended, as_reported=as_reported)
                    has_comparison = bool(previous.get("reported_changes"))
                    if _clock(now) - _clock(captured_at) <= _FACTS_TTL and (has_comparison or not refresh_missing_comparison):
                        return previous
                except (ValueError, AttributeError, DecimalException, RecursionError):
                    pass
        try:
            raw = self._download(url, deadline, MAX_COMPANY_FACTS_BYTES)
            captured_at = self._now()
            reported = _issuer_financials(listing, json.loads(raw, parse_float=Decimal), captured_at,
                                          compared_accession=compared_accession, extended=extended, as_reported=as_reported)
        except SECNotFound:
            return previous if previous is not None else _empty_financial_fields(self._now())
        except (ResearchError, OSError, ValueError, AttributeError, DecimalException, RecursionError):
            return previous if previous is not None else _empty_financial_fields()
        if self._history_archive is not None:
            try:
                self._history_archive.index_company_facts(cik, raw, retrieved_at=captured_at, now=self._now())
            except (sqlite3.Error, OSError, ValueError, DecimalException, RecursionError):
                pass  # Storage availability does not invalidate a verified source response.
        return reported

    def _confirmed(self, symbol, cik, exchange, deadline, *, market=False):
        """Return the catalog listing for an exact (symbol, CIK, exchange) or raise ListingNotFound.

        With `market=True` the catalog must be under a day old and the symbol unique
        across exchanges, so a quote cannot be attached to the wrong issuer.
        """
        if (not isinstance(symbol, str) or not _SYMBOL.fullmatch(symbol)
                or not isinstance(cik, str) or not _CIK.fullmatch(cik) or int(cik) == 0
                or not isinstance(exchange, str) or exchange not in _EXCHANGES):
            raise ValueError("Choose an exact SEC listing.")
        catalog = self._current(deadline)
        if catalog is None or (market and _clock(self._now()) - _clock(catalog[0]) > _CATALOG_TTL):
            raise ResearchError("The SEC catalog is unavailable.")
        listing = catalog[1].get((symbol, cik, exchange))
        if listing is None:
            raise ListingNotFound("SEC does not currently associate that ticker and exchange with the selected company.")
        if market and sum(key[0] == symbol for key in catalog[1]) != 1:
            raise ListingNotFound("The exact market symbol is ambiguous.")
        return listing

    def confirmed_listing(self, symbol, cik, exchange):
        return self._confirmed(symbol, cik, exchange, self._sec.monotonic() + _SEARCH_SECONDS)

    def archived_earnings(self):
        """Return archived earnings releases for every issuer in LISTED_EARNINGS_ISSUERS, keyed `cik:symbol:exchange`."""
        releases = {}
        if self._earnings_archive is not None:
            for symbol, (cik, exchange) in LISTED_EARNINGS_ISSUERS.items():
                items = self._earnings_archive.releases(cik)
                if items:
                    releases[f"{cik}:{symbol}:{exchange}"] = items
        return {"schema_version": "sec-listed-earnings-v1", "releases": releases}

    def confirmed_market_listing(self, symbol, cik, exchange):
        return self._confirmed(symbol, cik, exchange, self._sec.monotonic() + _SEARCH_SECONDS, market=True)

    def insider_history(self, symbol, cik, exchange):
        return self._insider.read(self.confirmed_listing(symbol, cik, exchange))

    def refresh_followed_insider(self, symbol, cik, exchange):
        listing = self.confirmed_listing(symbol, cik, exchange)
        return refresh_recent_insider(self._insider, self._sec, listing, now=self._now, limit=1)

    def watched_filings(self, symbol, cik, exchange):
        """Return `(retrieved_at, filings)` from a fresh (uncached) submissions read, newest 12 filings."""
        deadline = self._sec.monotonic() + _DETAIL_SECONDS
        listing = self._confirmed(symbol, cik, exchange, deadline)
        snapshot = self._sec.submissions_snapshot(listing, deadline=deadline, maximum_bytes=MAX_LISTING_SUBMISSIONS_BYTES,
                                                  allow_cached=False)
        return snapshot.retrieved_at, _filed_records(listing, snapshot)[:_LISTING_LIMIT]

    def report_changes(self, symbol, cik, exchange, accession, *, as_reported=False):
        """Return the `sec-listing-report-v1` comparison for one 10-K/10-Q/20-F/40-F accession.

        Adds management context when retained or acquirable; acquisition is retried at
        most every 120 s per filing and only when at least 2 s of the deadline remain.
        """
        if not isinstance(accession, str) or _ACCESSION.fullmatch(accession) is None:
            raise ValueError("Choose an exact SEC report.")
        deadline = self._sec.monotonic() + _DETAIL_SECONDS
        listing = self._confirmed(symbol, cik, exchange, deadline)
        snapshot = self._sec.submissions_snapshot(listing, deadline=deadline, maximum_bytes=MAX_LISTING_SUBMISSIONS_BYTES)
        filing = next((entry for entry in _filed_records(listing, snapshot) if entry["accession"] == accession), None)
        if filing is None or filing["form"] not in _REPORT_FORMS:
            raise ListingNotFound("The SEC did not confirm a statement report with this identity.")
        checked, report = self._exact_report_comparison(listing, filing, deadline, as_reported=as_reported)
        result = {"schema_version": "sec-listing-report-v1", "listing": listing, "filing": filing,
                  "financials_retrieved_at": checked, "comparison": report,
                  "status": "available" if report is not None else "no_comparable_period" if checked is not None else "unavailable"}
        management = self.read_report_context(cik, filing)
        if management is None and self._management.supports(filing):
            management = self._acquire_report_context(cik, filing, deadline)
        if management is not None:
            result["management_context"] = management
        return result

    def _acquire_report_context(self, cik, filing, deadline):
        if self._report_documents is None:
            return None
        key = (cik, filing["accession"])
        with self._report_attempt_lock:
            now = self._sec.monotonic()
            if deadline - now < _MANAGEMENT_MIN_SECONDS or self._report_attempts.get(key, 0) > now:
                return None
            self._report_attempts[key] = now + _MANAGEMENT_RETRY_SECONDS
            self._report_attempts.move_to_end(key)
            if len(self._report_attempts) > _MANAGEMENT_RECENT_LIMIT:
                self._report_attempts.popitem(last=False)
        try:
            return self.retain_report_context(cik, filing, self._report_documents,
                                              deadline=min(deadline, now + _MANAGEMENT_MAX_SECONDS))
        except (ResearchError, OSError, ValueError, RecursionError):
            return None

    def _exact_report_comparison(self, listing, filing, deadline, *, as_reported, refresh_missing_comparison=False):
        accession, filed, form = (filing[key] for key in ("accession", "filed_at", "form"))
        facts = self._reported_financial_fields(listing, deadline, compared_accession=accession, as_reported=as_reported,
                                                refresh_missing_comparison=refresh_missing_comparison)
        kind = "quarterly" if form in {"10-Q", "10-Q/A"} else "annual"
        report = facts.get("reported_changes", {}).get(kind)
        if report is not None:
            allowed_urls = {filing["document_url"], filing_url(listing["cik"], accession, f"{accession}-index.htm"),
                            filing_url(listing["cik"], accession, f"{accession}-index.html")}
            if ((report["accession"], report["filed_at"], report["form"]) != (accession, filed, form)
                    or report["filing_url"] not in allowed_urls):
                report = None
        return facts["financials_retrieved_at"], report

    def financial_preview(self, symbol, cik, exchange, filing):
        """Use the watch's already verified filing identity to return same-filing comparative figures."""
        deadline = self._sec.monotonic() + _DETAIL_SECONDS
        listing = self._confirmed(symbol, cik, exchange, deadline)
        accession, filed, form, url = (filing[key] for key in ("accession", "filed_at", "form", "document_url"))
        if form not in _REPORT_FORMS or not _ACCESSION.fullmatch(accession):
            return None
        identity = FilingIdentity(cik, accession, form, url.rsplit("/", 1)[-1], filed)
        if identity.document_url(identity.primary_filename) != url:
            return None
        recently_filed = (_clock(self._now()).date() - date.fromisoformat(filed)).days <= 7
        checked, report = self._exact_report_comparison(listing, filing, deadline, as_reported=True,
                                                        refresh_missing_comparison=recently_filed)
        if report is None or checked is None:
            return None
        return {"financials_retrieved_at": checked, "comparison": report}

    def detail(self, symbol, cik, exchange, *, extended=False, as_reported=False):
        """Return the `sec-listing-detail-v1` record: filings, company profile, business passages and financials.

        Re-raises ListingNotFound; any other filing-read failure returns the partial
        record without financials rather than raising.
        """
        deadline = self._sec.monotonic() + _DETAIL_SECONDS
        listing = self._confirmed(symbol, cik, exchange, deadline)
        record = {"schema_version": "sec-listing-detail-v1", "listing": listing, "filings_retrieved_at": None,
                  "filings": [], "company_profile": None, **_empty_financial_fields()}
        if self._earnings_archive is not None and LISTED_EARNINGS_ISSUERS.get(symbol) == (cik, exchange):
            releases = self._earnings_archive.releases(cik)
            if releases:
                record["earnings_releases"] = releases
        if extended:
            record["financials_depth"] = "extended"
        try:
            snapshot = self._sec.submissions_snapshot(listing, deadline=deadline, maximum_bytes=MAX_LISTING_SUBMISSIONS_BYTES)
            filings = _filed_records(listing, snapshot)
            record["filings"] = filings[:_LISTING_LIMIT]
            record["filings_retrieved_at"] = snapshot.retrieved_at
            record["company_profile"] = _company_profile(snapshot, filings)
            if self._industry_index is not None:
                try:
                    self._industry_index.retain(cik, snapshot, now=self._now())
                except (OSError, ValueError, sqlite3.Error):
                    pass  # A missing index must not hide the original issuer profile.
            report = record["company_profile"]["business_report"]
            if report is not None and (passages := self._business.read(cik, report, now=self._now())) is not None:
                record["company_profile"]["business_passages"] = passages
        except ListingNotFound:
            raise
        except (ResearchError, OSError, ValueError, RecursionError):
            return record
        record.update(self._reported_financial_fields(listing, deadline, extended=extended, as_reported=as_reported))
        return record

    def index_company_business(self, listing, documents):
        """Acquire an exact original annual report outside the interactive filing-read deadline."""
        record = self.detail(listing["symbol"], listing["cik"], listing["exchange"])
        profile = record["company_profile"] or {}
        if "business_passages" in profile:
            return profile["business_passages"]
        report = profile.get("business_report")
        if report is None or report["form"] not in {"10-K", "20-F"}:
            return None
        return self._business.acquire(listing["cik"], report, documents)

    def retain_report_context(self, cik, filing, documents, *, deadline=None):
        return self.read_report_context(cik, filing) or self._management.acquire(cik, filing, documents, deadline=deadline)

    def read_report_context(self, cik, filing):
        return self._management.read(cik, filing, now=self._now())

    def holdings_filings(self, identities):
        """Return the three newest filings for each held listing; unmatched holdings are `unconfirmed`."""
        result = holdings_response(identities)
        deadline = self._sec.monotonic() + _DETAIL_SECONDS
        matches = self._held_listings(identities, deadline)
        if matches is None:
            return result
        for row, listing in zip(result["results"], matches, strict=True):
            if listing is None:
                row["status"] = "unconfirmed"
                continue
            try:
                snapshot = self._sec.submissions_snapshot(listing, deadline=deadline, maximum_bytes=MAX_LISTING_SUBMISSIONS_BYTES)
                filings = _filed_records(listing, snapshot)
            except ListingNotFound:
                row["status"] = "unconfirmed"
            except (ResearchError, OSError, ValueError, RecursionError):
                pass
            else:
                row.update(status="available", listing=listing, filings_retrieved_at=snapshot.retrieved_at, filings=filings[:3])
        return result

    def match_market_holdings(self, identities):
        return self._held_listings(identities, self._sec.monotonic() + _SEARCH_SECONDS, market=True)

    def _held_listings(self, identities, deadline, *, market=False):
        """Match `(ticker, exchange)` pairs to unique catalog listings, or None per pair if ambiguous.

        Returns None overall when the catalog is unavailable (or over a day old with `market`).
        """
        catalog = self._current(deadline)
        if catalog is None or (market and _clock(self._now()) - _clock(catalog[0]) > _CATALOG_TTL):
            return None
        keys = [(ticker.replace(".", "-"), exchange) for ticker, exchange in identities]
        candidates = {key: [] for key in keys}
        ticker_count = Counter(key[0] for key in catalog[1]) if market else None
        for listing in catalog[1].values():
            key = (listing["symbol"].replace(".", "-"), listing["exchange"])
            if key in candidates:
                candidates[key].append(listing)
        matches = [candidates[key][0] if len(candidates[key]) == 1 else None for key in keys]
        return [listing if (listing is None or ticker_count is None or ticker_count[listing["symbol"]] == 1) else None for listing in matches]
