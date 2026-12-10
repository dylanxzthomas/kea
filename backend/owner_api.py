"""Opt-in authenticated loopback owner API: drafts, SEC research, markets and brokerage reads.

Reads existing SQLite snapshots of unpublished private owner drafts and, when the
matching capability is injected, public SEC filing metadata and financial facts,
listing search/detail, stock screens, market prices, issuer news and calendars,
analyst coverage and a read-only brokerage portfolio. Every request needs the
64-hex owner bearer token. Run standalone (`main`), this server has no model,
budget or write capability: `do_POST` always answers 405.

`assistant_api.make_handler` subclasses the handler built here and adds the POST
routes (questions, research jobs, brokerage connect, listing watch), the analyst
routes and Supabase member sign-in; `assistant_runtime` is what the private host
actually runs.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

import argparse
import hmac
import json
import os
from pathlib import Path
import re
from urllib.parse import parse_qs, urlsplit

from .annual_revenue_mix import EXPANDED_MIX_SYMBOLS
from .analyst.filing_evidence import ANALYST_EVIDENCE_ROUTE
from .earnings_headline import PEER_EARNINGS_SYMBOLS
from .financial_history import FinancialHistoryBusy, FinancialHistoryUnavailable, OwnerFinancialHistory
from .http_limits import BoundedHTTPServer, PrivateHTTPSOriginPolicy, RateLimits, RequestLimiter
from .insider_history import INSIDER_ROUTE
from .issuer_calendar import CALENDAR_SOURCES, IssuerCalendar
from .issuer_dividends import DIVIDEND_ROUTE, IssuerDividends
from .owner_treasury import TREASURY_ROUTE, OwnerTreasury
from .owner_industry import INDUSTRY_PEERS_ROUTE, SCREEN_INDUSTRIES_ROUTE, valid_industry_code
from .issuer_news import IssuerNewsProvider, SOURCES as ISSUER_NEWS_SOURCES
from .owner_analyst import ANALYST_ROUTE, LISTING_ANALYST_ROUTE, OwnerAnalystCoverage, analyst_snapshot
from .owner_annual_report import AnnualReportError, OwnerAnnualReport
from .owner_brokerage import (BROKERAGE_ACTIVITY_ROUTE, BROKERAGE_HISTORY_ROUTE, BROKERAGE_OPTIONS_ROUTE, BROKERAGE_ROUTE,
                              OwnerBrokerage, activity_window, brokerage_activity_response, brokerage_connect_response,
                              brokerage_history_response, brokerage_options_response, brokerage_response, valid_history_account)
from .owner_listings import (
    DETAIL_ROUTE, EARNINGS_ARCHIVE_ROUTE, HOLDINGS_FILINGS_ROUTE, LISTING_REPORT_ROUTE, SEARCH_ROUTE, ListingNotFound, OwnerSECListings,
    holding_queries, holdings_response, listing_search_response,
)
from .owner_stock_screen import EXTENDED_SCREEN_FIELDS, EXTENDED_SCREEN_VERSIONS, STOCK_SCREEN_ROUTE, SCREEN_FIELDS, GrowthAndMargin, supported_screen
from .owner_trailing_financials import TRAILING_FINANCIALS_ROUTE
from .owner_valuation_reference import VALUATION_REFERENCE_ROUTE
from .owner_market import (LISTING_MARKET_ROUTE, LISTING_QUOTES_ROUTE, MARKET_BENCHMARK_ROUTE, MARKET_BENCHMARK_TICKER, MARKET_BENCHMARK_TICKERS,
                           MARKET_PREFIX, MARKET_RANGES,
                           OwnerMarketData, market_response, quote_batch_response)
from .owner_projection import (
    MAX_OWNER_RESPONSE_BYTES, OWNER_WARNINGS, OwnerUnavailable,
    project_owner_draft, project_summary,
)
from .owner_quarter_report import OwnerQuarterReport, QuarterReportBusy, QuarterReportUnavailable
from .research_api import COMPANIES, COMPANY_BY_SYMBOL, ResearchError, make_handler as reader_handler, utc_now
from .storage import PilotStore, StorageError
from .owner_filings import FilingCheckBusy, FilingCheckUnavailable, OwnerFilingChecker


_VERSION = re.compile(r"research:[0-9a-f]{64}\Z", re.ASCII)
_TOKEN = re.compile(r"[0-9a-fA-F]{64}\Z", re.ASCII)
TOKEN_ENV = "OWNER_RESEARCH_TOKEN"
# Cold catalog/lists/desk reads plus one bounded refresh and navigation can
# exceed the reader's twelve-token burst. Sustained/global limits stay shared.
OWNER_RATE_LIMITS = RateLimits(peer_burst=32)


def _version_id(value):
    if not isinstance(value, str) or not _VERSION.fullmatch(value):
        raise ValueError("Invalid version identity.")
    return value


class DatabaseOwnerReader:
    """Bounded reads in one read transaction, including publication absence.

    The service receives this capability rather than a writable PilotStore.
    Insertion order is deliberate: generation clocks are not a SQL sort key.
    """
    def __init__(self, path):
        self.path = Path(path)

    def list_versions(self, company_id, *, limit=3):
        """Return up to `limit` (1-3) newest unpublished drafts for a catalog company, newest first.

        Returns `(versions, has_more)`. Published versions are excluded; raises ValueError
        for an unknown company or out-of-range limit and StorageError if a stored row's
        identity disagrees with its packet.
        """
        if type(limit) is not int or not 1 <= limit <= 3 or company_id not in {company["cik"] for company in COMPANY_BY_SYMBOL.values()}:
            raise ValueError("Invalid bounded owner lookup.")
        with PilotStore(self.path, read_only=True) as store:
            store.connection.execute("BEGIN")
            rows = store.connection.execute(
                "SELECT CASE WHEN typeof(r.id)='text' AND length(r.id)=73 THEN r.id END "
                "FROM research r WHERE r.company_id=? AND NOT EXISTS "
                "(SELECT 1 FROM publications p WHERE p.version_id=r.id) ORDER BY r.rowid DESC LIMIT ?",
                (company_id, limit + 1),
            ).fetchall()
            versions = []
            for (identifier,) in rows[:limit]:
                _version_id(identifier)
                version = store.get_version(identifier)
                if version is None or version.packet.company_id != company_id:
                    raise StorageError("Stored owner lookup identity is inconsistent.")
                versions.append(version)
            return tuple(versions), len(rows) > limit

    def get_version(self, company_id, version_id):
        """Return one unpublished draft by version id for a catalog company.

        Raises OwnerUnavailable if the version is missing, belongs to another company or
        has been published, and StorageError if the stored packet's company disagrees.
        """
        _version_id(version_id)
        if company_id not in {company["cik"] for company in COMPANY_BY_SYMBOL.values()}:
            raise ValueError("Invalid company lookup.")
        with PilotStore(self.path, read_only=True) as store:
            store.connection.execute("BEGIN")
            exists = store.connection.execute(
                "SELECT 1 FROM research r WHERE r.id=? AND r.company_id=? AND NOT EXISTS "
                "(SELECT 1 FROM publications p WHERE p.version_id=r.id)", (version_id, company_id),
            ).fetchone()
            if exists is None:
                raise OwnerUnavailable()
            version = store.get_version(version_id)
            if version is None or version.packet.company_id != company_id:
                raise StorageError("Stored owner lookup identity is inconsistent.")
            return version


class OwnerResearchService:
    """Owner-route facade over injected read capabilities.

    Every capability argument is optional and type-checked; a missing one makes its
    routes answer "not configured"/fallback payloads instead of failing.
    `owner_inspection=True` is required as an explicit opt-in.
    """
    def __init__(self, reader, *, owner_inspection=False, now=utc_now, filing_checker=None, financial_history=None,
                 quarter_report=None, annual_report=None, market_data=None, issuer_news=None, issuer_calendar=None,
                 brokerage=None, listings=None, analyst=None, issuer_dividends=None, treasury=None):
        if owner_inspection is not True:
            raise ValueError("Explicit private owner inspection is required.")
        self.reader, self.now = reader, now
        if filing_checker is not None and not isinstance(filing_checker, OwnerFilingChecker):
            raise ValueError("An explicit bounded filing-check capability is required.")
        if financial_history is not None and not isinstance(financial_history, OwnerFinancialHistory):
            raise ValueError("An explicit bounded financial-history capability is required.")
        if quarter_report is not None and not isinstance(quarter_report, OwnerQuarterReport):
            raise ValueError("An explicit bounded quarter-report capability is required.")
        if annual_report is not None and not isinstance(annual_report, OwnerAnnualReport):
            raise ValueError("An explicit bounded annual-report capability is required.")
        if market_data is not None and not isinstance(market_data, OwnerMarketData):
            raise ValueError("An explicit bounded market-data capability is required.")
        if issuer_news is not None and not isinstance(issuer_news, IssuerNewsProvider):
            raise ValueError("An explicit issuer headline capability is required.")
        if issuer_calendar is not None and not isinstance(issuer_calendar, IssuerCalendar):
            raise ValueError("An explicit issuer calendar capability is required.")
        if brokerage is not None and not isinstance(brokerage, OwnerBrokerage):
            raise ValueError("An explicit read-only brokerage capability is required.")
        if listings is not None and not isinstance(listings, OwnerSECListings):
            raise ValueError("An explicit SEC listing capability is required.")
        if analyst is not None and not isinstance(analyst, OwnerAnalystCoverage):
            raise ValueError("An explicit analyst data capability is required.")
        if issuer_dividends is not None and not isinstance(issuer_dividends, IssuerDividends):
            raise ValueError("An explicit issuer dividend capability is required.")
        if treasury is not None and not isinstance(treasury, OwnerTreasury):
            raise ValueError("An explicit Treasury reference capability is required.")
        self.market_data = market_data
        self.issuer_news = issuer_news
        self.issuer_calendar = issuer_calendar
        self.issuer_dividends = issuer_dividends
        self.treasury = treasury
        self.brokerage = brokerage
        self.listings = listings
        self.analyst = analyst
        self.filing_checker = filing_checker
        self.financial_history = financial_history
        self.quarter_report_reader = quarter_report
        self.annual_report_reader = annual_report

    def companies(self):
        """Return the fixed research catalog (`owner-companies-v1`)."""
        return {"schema_version": "owner-companies-v1", "companies": [dict(company) for company in COMPANIES]}

    def drafts(self, symbol):
        """List up to three unpublished draft summaries for `symbol` (`owner-drafts-v1`)."""
        company = COMPANY_BY_SYMBOL[symbol]
        at = self.now()
        versions, has_more = self.reader.list_versions(company["cik"], limit=3)
        return {"schema_version": "owner-drafts-v1", "inspected_at": at, "symbol": symbol,
                "items": [project_summary(version, company=company, now=at) for version in versions],
                "has_more": has_more, "warnings": list(OWNER_WARNINGS)}

    def draft(self, symbol, version_id):
        """Return the projected owner view of one unpublished draft."""
        company = COMPANY_BY_SYMBOL[symbol]
        version = self.reader.get_version(company["cik"], version_id)
        return project_owner_draft(version, company=company, now=self.now())

    def filings(self, symbols):
        """Run a bounded SEC filing-metadata check for `symbols`; raises FilingCheckUnavailable if not configured."""
        if self.filing_checker is None:
            raise FilingCheckUnavailable()
        return self.filing_checker.check(symbols)

    def financials(self, symbol, *, extended=False, peer_earnings=False, microsoft_earnings=False,
                   revenue_mix=False, expanded_revenue_mix=False, deep=False):
        """Return SEC financial history for a catalog symbol, hiding fields older app builds reject.

        The keyword flags come from request headers the app sends once it can decode the
        newer fields: peer/Microsoft earnings archives, TSM's quarterly revenue mix and
        the expanded revenue mix. Without the flag those fields are dropped.
        """
        if self.financial_history is None:
            raise FinancialHistoryUnavailable()
        result = self.financial_history.history(symbol, extended=extended, deep=deep)
        hidden = set()
        if (not peer_earnings and symbol in PEER_EARNINGS_SYMBOLS) or (symbol == "MSFT" and not microsoft_earnings):
            # Older iPhone builds reject unfamiliar issuers in the optional archive.
            hidden.add("earnings_releases")
        if not revenue_mix and symbol == "TSM":
            hidden.add("quarterly_revenue_mix")
        if not expanded_revenue_mix and symbol in EXPANDED_MIX_SYMBOLS:
            hidden.update(("annual_revenue_mix", "quarterly_revenue_mix"))
        return {field: value for field, value in result.items() if field not in hidden} if hidden else result

    def market(self, symbol, period):
        """Return price history for a catalog symbol, or a `not_configured` market response if no feed is set."""
        if self.market_data is None:
            return market_response(symbol, period)
        return self.market_data.read(symbol, period)

    def market_quotes(self, tickers):
        """Return 1D quotes for catalog tickers (`not_configured` responses if no feed is set)."""
        if self.market_data is None:
            return quote_batch_response(market_response(ticker, "1D") for ticker in tickers)
        return self.market_data.read_quotes(tickers)

    def market_benchmark(self, period, symbol=MARKET_BENCHMARK_TICKER):
        """Return price history for a benchmark ticker (default MARKET_BENCHMARK_TICKER)."""
        if self.market_data is None:
            return market_response(symbol, period)
        return self.market_data.read_listing(symbol, period)

    def listing_market(self, symbol, cik, exchange, period):
        """Confirm an SEC listing (symbol, CIK, exchange) and return its price history.

        Raises ResearchError if listings are not configured; ListingNotFound propagates
        from the listing check.
        """
        if self.listings is None:
            raise ResearchError("SEC listing market identity is unavailable.")
        listing = self.listings.confirmed_market_listing(symbol, cik, exchange)
        result = market_response(symbol, period) if self.market_data is None else self.market_data.read_listing(symbol, period)
        return {"schema_version": "sec-listing-market-v1", "listing": listing, "market": result}

    def listing_quotes(self, identities):
        """Return 1D quotes for brokerage holdings matched to SEC listings.

        Each row is `confirmed` (with a market quote), `unconfirmed` (the SEC did not
        match it) or `unavailable` (listings not configured).
        """
        matches = self.listings.match_market_holdings(identities) if self.listings is not None else None
        quotes = {}
        if matches is not None:
            symbols = list(dict.fromkeys(listing["symbol"] for listing in matches if listing is not None))
            if symbols:
                values = ([market_response(ticker, "1D") for ticker in symbols] if self.market_data is None
                          else self.market_data.read_listing_quotes(symbols)["quotes"])
                quotes = {value["ticker"]: value for value in values}
        rows = []
        for (symbol, exchange), listing in zip(identities, matches if matches is not None else [None] * len(identities), strict=True):
            rows.append({"requested_symbol": symbol, "exchange": exchange, "listing": listing,
                         "status": "confirmed" if listing is not None else "unconfirmed" if matches is not None else "unavailable",
                         "market": quotes[listing["symbol"]] if listing is not None else None})
        return {"schema_version": "sec-listing-quotes-v1", "results": rows}

    def brokerage_portfolio(self):
        """Return the read-only brokerage snapshot, or a `not_configured` response."""
        if self.brokerage is None:
            return brokerage_response("not_configured")
        return self.brokerage.read()

    def brokerage_history(self, account):
        """Return up to a year of daily value for one brokerage account, or a `not_configured` response."""
        if self.brokerage is None:
            return brokerage_history_response(account, "not_configured")
        return self.brokerage.history(account)

    def brokerage_activity(self, account, *, end=None, offset=0):
        """Return one page of the 90-day activity window ending `end`, or a `not_configured` response."""
        if self.brokerage is None:
            return brokerage_activity_response(account, "not_configured")
        return self.brokerage.activity(account, end=end, offset=offset)

    def brokerage_connection_options(self):
        """Return the priority brokers the connection portal can preselect, or a `not_configured` response."""
        if self.brokerage is None:
            return brokerage_options_response("not_configured")
        return self.brokerage.connection_options()

    def brokerage_connection_portal(self, broker=None, *, account=None):
        """Return a read-only SnapTrade portal URL: generic, for one broker, or to reconnect `account`."""
        if self.brokerage is None:
            return brokerage_connect_response("not_configured")
        if account is not None:
            return self.brokerage.connection_portal(account=account)
        return self.brokerage.connection_portal() if broker is None else self.brokerage.connection_portal(broker)

    def listing_analyst(self, symbol, cik, exchange):
        """Confirm an SEC listing and return its analyst-coverage snapshot."""
        if self.listings is None:
            raise ResearchError("SEC analyst listing identity is unavailable.")
        listing = self.listings.confirmed_market_listing(symbol, cik, exchange)
        snapshot = (analyst_snapshot(symbol, cik, verified_listing=True) if self.analyst is None
                    else self.analyst.read_listing(listing))
        return {"schema_version": "sec-listing-analyst-v1", "listing": listing, "analyst": snapshot}

    def listing_analyst_evidence(self, symbol, cik, exchange):
        """Build the analyst evidence packet for a confirmed listing.

        Starts from SEC Company Facts (reusing retained facts when present) and, for TSM
        and ANT only, adds retained issuer filings (TSM audited annual and interim
        reports; ANT prospectus annual and quarterly figures). `status` becomes
        `issuer_filings_only` or `newer_issuer_filing` when those cover a later period
        than Company Facts.
        """
        retained = self.financial_history.retained_company_facts if self.financial_history is not None else None
        packet = self.listings.analyst_evidence(symbol, cik, exchange, retained_snapshot=retained)
        issuer_filings = {}
        periods = []
        if (symbol, cik) == ("TSM", COMPANY_BY_SYMBOL["TSM"]["cik"]):
            annual = self.financial_history.retained_tsm_annual() if self.financial_history is not None else None
            if annual:
                issuer_filings["audited_annual"] = annual
                periods.extend(item["period_end"] for item in annual["reports"])
            quarters = self.quarter_report_reader.retained_reports() if self.quarter_report_reader is not None else []
            if quarters:
                issuer_filings["interim_reports"] = quarters
                periods.extend(item["current"]["period_end"] for item in quarters)
        elif (symbol, cik) == ("ANT", COMPANY_BY_SYMBOL["ANT"]["cik"]) and self.annual_report_reader is not None:
            for field, read in (("audited_annual_revenue", self.annual_report_reader.report),
                                ("unaudited_prospectus_quarters", self.annual_report_reader.quarterly_prospectus)):
                try:
                    report = read()["report"]
                except (OSError, AnnualReportError):
                    continue
                if report:
                    issuer_filings[field] = report
                    if field == "audited_annual_revenue":
                        periods.append(report["current"]["period_end"])
                    else:
                        periods.extend(item["period_end"] for item in report["quarterly"])
        packet["issuer_filings"] = issuer_filings
        if periods:
            if packet["financials"] is None:
                packet["status"] = "issuer_filings_only"
            elif max(periods) > packet["financials"]["latest_report"]["period_end"]:
                packet["status"] = "newer_issuer_filing"
        return packet

    def quarter_report(self):
        """Return the TSM interim quarter report; raises QuarterReportUnavailable if not configured."""
        if self.quarter_report_reader is None:
            raise QuarterReportUnavailable()
        return self.quarter_report_reader.report()

    def annual_report(self):
        """Return the ANT audited annual prospectus report; raises AnnualReportError if not configured."""
        if self.annual_report_reader is None:
            raise AnnualReportError()
        return self.annual_report_reader.report()

    def quarterly_prospectus(self):
        """Return ANT's unaudited quarterly prospectus figures; raises AnnualReportError if not configured."""
        if self.annual_report_reader is None:
            raise AnnualReportError()
        return self.annual_report_reader.quarterly_prospectus()


def _legacy_revenue_fields(payload, issuer=None):
    """Keep the original filed amounts and metadata an older Kea reader can validate."""
    if isinstance(payload, list):
        return [_legacy_revenue_fields(row, issuer) for row in payload]
    if not isinstance(payload, dict):
        return payload
    listing = payload.get("listing")
    issuer = payload.get("cik") or (listing.get("cik") if isinstance(listing, dict) else None) or issuer
    omit = {"revenue_concept", "revenue_net_of_interest"} if issuer in ("0000927628", "0001568651") else ()
    return {key: _legacy_revenue_fields(value, issuer) for key, value in payload.items() if key not in omit}


def make_handler(service, *, token, limiter=None, request_policy=None, maximum_request_body_bytes=0, extra_post_paths=()):
    """Build the owner HTTP handler class on top of the public reader handler.

    Requires the 64-hex owner bearer token on every request (constant-time compare;
    any Cookie header is refused). GET routes are validated strictly: unknown or
    duplicate query fields answer 400. Responses over MAX_OWNER_RESPONSE_BYTES become
    503. Several `Kea-*` request headers opt an app build into newer response shapes;
    without them the legacy shape is served. POST is 405 here; `extra_post_paths`
    only admits bodies for a subclass (assistant_api) that implements do_POST.
    """
    if not isinstance(token, str) or not _TOKEN.fullmatch(token):
        raise ValueError("Configure a dedicated bounded owner session token.")
    Base = reader_handler(service, limiter=RequestLimiter(OWNER_RATE_LIMITS) if limiter is None else limiter,
                          request_policy=request_policy, maximum_request_body_bytes=maximum_request_body_bytes,
                          extra_post_paths=extra_post_paths)
    class Handler(Base):
        def parse_request(self):
            if not super().parse_request():
                return False
            values = self.headers.get_all("Authorization", [])
            candidate = values[0][7:] if len(values) == 1 and values[0].startswith("Bearer ") else ""
            if self.headers.get_all("Cookie", []) or not _TOKEN.fullmatch(candidate) or not hmac.compare_digest(candidate, token):
                self.send_json(401, {"error": "Private owner authentication is required."})
                return False
            return True

        def send_json(self, status, payload, *, retry_after=None):
            data = json.dumps(payload, ensure_ascii=False, allow_nan=False).encode("utf-8")
            if len(data) > MAX_OWNER_RESPONSE_BYTES:
                status, payload = 503, {"error": "Private research exceeds the bounded inspection response."}
            super().send_json(status, payload, retry_after=retry_after)

        def send_financial_json(self, payload):
            """Send a 200, stripping revenue-concept fields unless the client sent `Kea-Revenue-Concepts: 2`."""
            if self.headers.get_all("Kea-Revenue-Concepts", []) != ["2"]:
                payload = _legacy_revenue_fields(payload)
            self.send_json(200, payload)

        def send_listing_filings(self, payload):
            """Send filing lists, dropping `material_agreement` notice kinds unless the client sent `Kea-Listing-Notice-Kinds: 2`."""
            # The existing iPhone build decodes this optional enum strictly. Give it the
            # original document without the new category so the whole filing list stays readable.
            if self.headers.get_all("Kea-Listing-Notice-Kinds", []) != ["2"]:
                def legacy(entry):
                    rows = [{key: value for key, value in filing.items() if key != "notice_kind"}
                            if filing.get("notice_kind") == "material_agreement" else filing
                            for filing in entry["filings"]]
                    return {**entry, "filings": rows}

                payload = ({**payload, "results": [legacy(entry) for entry in payload["results"]]}
                           if "results" in payload else legacy(payload))
            self.send_financial_json(payload)

        def do_GET(self):
            if len(self.path) > 512:
                self.send_json(400, {"error": "The private inspection request is invalid."})
                return
            try:
                target = urlsplit(self.path)
                if target.scheme or target.netloc or target.fragment:
                    raise ValueError()
                if target.path == EARNINGS_ARCHIVE_ROUTE:
                    if target.query:
                        raise ValueError()
                    if service.listings is None:
                        self.send_json(404, {"error": "Listed earnings coverage is unavailable."})
                    else:
                        self.send_json(200, service.listings.archived_earnings())
                    return
                if target.path.startswith(MARKET_PREFIX):
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=1)
                    symbol = target.path[len(MARKET_PREFIX):]
                    if symbol not in COMPANY_BY_SYMBOL or set(values) != {"range"} or values["range"][0] not in MARKET_RANGES:
                        raise ValueError()
                    self.send_json(200, service.market(symbol, values["range"][0]))
                    return
                if target.path == MARKET_BENCHMARK_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
                    periods = values.get("range", [])
                    symbols = values.get("symbol", [MARKET_BENCHMARK_TICKER])
                    if (set(values) - {"range", "symbol"} or len(periods) != 1 or periods[0] not in MARKET_RANGES
                            or len(symbols) != 1 or symbols[0] not in MARKET_BENCHMARK_TICKERS):
                        raise ValueError()
                    self.send_json(200, service.market_benchmark(periods[0], symbols[0]))
                    return
                if target.path == "/owner/v1/quotes":
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=1)
                    if set(values) != {"symbols"} or len(values["symbols"]) != 1:
                        raise ValueError()
                    tickers = values["symbols"][0].split(",")
                    if len(tickers) > len(COMPANY_BY_SYMBOL) or len(set(tickers)) != len(tickers) or any(ticker not in COMPANY_BY_SYMBOL for ticker in tickers):
                        raise ValueError()
                    self.send_json(200, service.market_quotes(tickers))
                    return
                if target.path == LISTING_MARKET_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=4)
                    required = ("symbol", "cik", "exchange", "range")
                    if set(values) != set(required) or any(len(value) != 1 for value in values.values()) or values["range"][0] not in MARKET_RANGES:
                        raise ValueError()
                    try:
                        self.send_json(200, service.listing_market(*(values[key][0] for key in required)))
                    except ListingNotFound:
                        self.send_json(404, {"error": "The SEC did not confirm this listing's exact market identity."})
                    except ResearchError:
                        self.send_json(503, {"error": "SEC listing market identity is temporarily unavailable."})
                    return
                if target.path == LISTING_QUOTES_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=10)
                    if set(values) != {"listing"}:
                        raise ValueError()
                    self.send_json(200, service.listing_quotes(holding_queries(values["listing"])))
                    return
                if target.path == BROKERAGE_OPTIONS_ROUTE:
                    if target.query:
                        raise ValueError()
                    self.send_json(200, service.brokerage_connection_options())
                    return
                if target.path == BROKERAGE_ROUTE:
                    if target.query:
                        raise ValueError()
                    self.send_json(200, service.brokerage_portfolio())
                    return
                if target.path in {BROKERAGE_HISTORY_ROUTE, BROKERAGE_ACTIVITY_ROUTE}:
                    is_activity = target.path == BROKERAGE_ACTIVITY_ROUTE
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3 if is_activity else 1)
                    allowed = {"account", "through", "offset"} if is_activity else {"account"}
                    if (not set(values) <= allowed or "account" not in values or any(len(parts) != 1 for parts in values.values())
                            or not valid_history_account(values["account"][0])):
                        raise ValueError()
                    account = values["account"][0]
                    if is_activity:
                        end, offset = activity_window(values.get("through", [None])[0], values.get("offset", [None])[0])
                        self.send_json(200, service.brokerage_activity(account, end=end, offset=offset))
                    else:
                        self.send_json(200, service.brokerage_history(account))
                    return
                if target.path == ANALYST_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=1)
                    if set(values) != {"symbol"} or len(values["symbol"]) != 1:
                        raise ValueError()
                    symbol = values["symbol"][0]
                    if symbol not in COMPANY_BY_SYMBOL:
                        raise ValueError()
                    cik = COMPANY_BY_SYMBOL[symbol]["cik"]
                    self.send_json(200, analyst_snapshot(symbol, cik) if service.analyst is None else service.analyst.read(symbol, cik))
                    return
                if target.path == LISTING_ANALYST_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
                    required = ("symbol", "cik", "exchange")
                    if set(values) != set(required) or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    try:
                        self.send_json(200, service.listing_analyst(*(values[key][0] for key in required)))
                    except ListingNotFound:
                        self.send_json(404, {"error": "The SEC did not confirm this listing's exact analyst identity."})
                    except ResearchError:
                        self.send_json(503, {"error": "SEC analyst listing identity is temporarily unavailable."})
                    return
                if target.path == ANALYST_EVIDENCE_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
                    required = ("symbol", "cik", "exchange")
                    if set(values) != set(required) or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    if service.listings is None:
                        self.send_json(404, {"error": "SEC listing evidence is not configured."})
                        return
                    try:
                        self.send_json(200, service.listing_analyst_evidence(*(values[key][0] for key in required)))
                    except ListingNotFound:
                        self.send_json(404, {"error": "No verified analyst evidence for this listing identity."})
                    except ResearchError:
                        self.send_json(503, {"error": "SEC listing identity is temporarily unavailable."})
                    return
                if target.path == INSIDER_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
                    required = ("symbol", "cik", "exchange")
                    if set(values) != set(required) or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    if service.listings is None:
                        self.send_json(404, {"error": "SEC ownership history is not configured."})
                        return
                    try:
                        self.send_json(200, service.listings.insider_history(*(values[key][0] for key in required)))
                    except ListingNotFound:
                        self.send_json(404, {"error": "The SEC did not confirm this listing's issuer."})
                    except ResearchError:
                        self.send_json(503, {"error": "SEC listing identity is temporarily unavailable."})
                    return
                if target.path == VALUATION_REFERENCE_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
                    if set(values) != {"symbol", "cik"} or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    company = COMPANY_BY_SYMBOL.get(values["symbol"][0])
                    if company is None or company["cik"] != values["cik"][0] or service.listings is None:
                        self.send_json(404, {"error": "No valuation source was verified for this exact issuer."})
                        return
                    if (company["symbol"] == "TSM" and self.headers.get_all("Kea-Valuation-Reference", []) == ["2"]
                            and service.financial_history is not None):
                        self.send_json(200, service.financial_history.tsm_valuation_reference())
                    else:
                        self.send_json(200, service.listings.dcf_reference(company))
                    return
                if target.path == TREASURY_ROUTE:
                    if target.query:
                        raise ValueError()
                    if service.treasury is None:
                        self.send_json(404, {"error": "Treasury reference is not configured."})
                    else:
                        self.send_json(200, service.treasury.reference())
                    return
                if target.path == DIVIDEND_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
                    if set(values) != {"symbol", "cik"} or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    if values["symbol"] != ["TSM"] or values["cik"] != ["0001046179"] or service.issuer_dividends is None:
                        self.send_json(404, {"error": "No published dividend schedule is configured for this listing."})
                        return
                    self.send_json(200, service.issuer_dividends.schedule())
                    return
                if target.path == TRAILING_FINANCIALS_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
                    if set(values) not in ({"symbol", "cik"}, {"symbol", "cik", "exchange"}) or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    if service.listings is None:
                        self.send_json(404, {"error": "Financial history is unavailable."})
                        return
                    symbol, cik = values["symbol"][0], values["cik"][0]
                    try:
                        if "exchange" in values:
                            company = service.listings.confirmed_listing(symbol, cik, values["exchange"][0])
                        else:
                            company = COMPANY_BY_SYMBOL.get(symbol)
                            if company is None or company["cik"] != cik:
                                raise ListingNotFound("This stock and issuer did not match.")
                        self.send_financial_json(service.listings.trailing_financials(company))
                    except ListingNotFound:
                        self.send_json(404, {"error": "No verified financial history for this listing identity."})
                    except ResearchError:
                        self.send_json(503, {"error": "SEC listing identity is temporarily unavailable."})
                    return
                if target.path == HOLDINGS_FILINGS_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=10)
                    if set(values) != {"listing"}:
                        raise ValueError()
                    identities = holding_queries(values["listing"])
                    self.send_listing_filings(holdings_response(identities) if service.listings is None else service.listings.holdings_filings(identities))
                    return
                if target.path == STOCK_SCREEN_ROUTE:
                    version = self.headers.get_all("Kea-Stock-Screen", [])
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=5)
                    extended_metrics = EXTENDED_SCREEN_VERSIONS.get(version[0], ()) if len(version) == 1 else ()
                    scoped = version == ["4"] or (bool(extended_metrics) and "industry" in values)
                    filtered = version == ["3"] or (version == ["4"] and ("minimum_growth" in values or "minimum_margin" in values))
                    keys = {"metric", "period"}
                    if scoped:
                        keys.add("industry")
                    if filtered:
                        keys.update({"minimum_growth", "minimum_margin"})
                    if set(values) != keys or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    metric, period = values["metric"][0], values["period"][0]
                    expanded = bool(extended_metrics) or scoped or filtered or version == ["2"]
                    if ((metric in EXTENDED_SCREEN_FIELDS or extended_metrics) and metric not in extended_metrics
                            or not supported_screen(metric, period, expanded=expanded)
                            or (filtered and metric not in SCREEN_FIELDS)):
                        raise ValueError()
                    criteria = GrowthAndMargin.parse(values["minimum_growth"][0], values["minimum_margin"][0]) if filtered else None
                    scope = {}
                    if scoped:
                        industry_code = values["industry"][0]
                        if not valid_industry_code(industry_code):
                            raise ValueError()
                        scope = {"industry_code": industry_code}
                    try:
                        if service.listings is None:
                            raise ResearchError("The SEC stock screen requires an archive.")
                        self.send_financial_json(service.listings.stock_screen(metric, period, expanded=expanded, criteria=criteria, **scope))
                    except ResearchError:
                        self.send_json(503, {"error": "The reported stock screen is temporarily unavailable."})
                    return
                if target.path == SCREEN_INDUSTRIES_ROUTE:
                    if target.query:
                        raise ValueError()
                    try:
                        if service.listings is None:
                            raise ResearchError("The SEC industry catalog requires a financial archive.")
                        self.send_json(200, service.listings.stock_screen_industries())
                    except ResearchError:
                        self.send_json(503, {"error": "The stock screener’s industry list is temporarily unavailable."})
                    return
                if target.path == INDUSTRY_PEERS_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
                    required = ("symbol", "cik", "exchange")
                    if set(values) != set(required) or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    try:
                        if service.listings is None:
                            raise ResearchError("Industry suggestions are not configured.")
                        self.send_json(200, service.listings.industry_peers(*(values[key][0] for key in required)))
                    except ListingNotFound:
                        self.send_json(404, {"error": "The SEC did not confirm this exact stock listing."})
                    except ResearchError:
                        self.send_json(503, {"error": "Industry suggestions are temporarily unavailable."})
                    return
                if target.path == LISTING_REPORT_ROUTE:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=4)
                    required = ("symbol", "cik", "exchange", "accession")
                    if set(values) != set(required) or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    if service.listings is None:
                        self.send_json(503, {"error": "SEC report research is temporarily unavailable."})
                        return
                    try:
                        as_reported = self.headers.get_all("Kea-Listing-Currency", []) == ["2"]
                        self.send_financial_json(service.listings.report_changes(*(values[key][0] for key in required), as_reported=as_reported))
                    except ListingNotFound:
                        self.send_json(404, {"error": "The SEC did not confirm this exact financial statement filing."})
                    except ResearchError:
                        self.send_json(503, {"error": "SEC report research is temporarily unavailable."})
                    return
                if target.path in {SEARCH_ROUTE, DETAIL_ROUTE}:
                    values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=3)
                    extended = self.headers.get_all("Kea-Listing-History", []) == ["2"]
                    as_reported = self.headers.get_all("Kea-Listing-Currency", []) == ["2"]
                    required = {"q"} if target.path == SEARCH_ROUTE else {"symbol", "cik", "exchange"}
                    if set(values) != required or any(len(value) != 1 for value in values.values()):
                        raise ValueError()
                    if target.path == SEARCH_ROUTE:
                        self.send_json(200, listing_search_response() if service.listings is None
                                       else service.listings.search(values["q"][0]))
                    elif service.listings is None:
                        self.send_json(503, {"error": "SEC listing research is temporarily unavailable."})
                    else:
                        try:
                            self.send_listing_filings(service.listings.detail(*(values[key][0] for key in ("symbol", "cik", "exchange")),
                                                                            extended=extended, as_reported=as_reported))
                        except ListingNotFound:
                            self.send_json(404, {"error": "The SEC did not confirm this listing identity."})
                        except ResearchError:
                            self.send_json(503, {"error": "SEC listing research is temporarily unavailable."})
                    return
                if target.path not in {"/owner/v1/companies", "/owner/v1/drafts", "/owner/v1/draft",
                                       "/owner/v1/filings", "/owner/v1/financials", "/owner/v1/quarter-report",
                                       "/owner/v1/annual-report", "/owner/v1/prospectus-financials", "/owner/v1/issuer-news", "/owner/v1/reporting-calendar"}:
                    self.send_json(404, {"error": "Endpoint not found."})
                    return
                if target.path == "/owner/v1/companies":
                    if target.query:
                        raise ValueError()
                    self.send_json(200, service.companies())
                    return
                values = parse_qs(target.query, keep_blank_values=True, strict_parsing=True, max_num_fields=2)
                if target.path == "/owner/v1/reporting-calendar":
                    if set(values) != {"symbols"} or len(values["symbols"]) != 1:
                        raise ValueError()
                    symbols = values["symbols"][0].split(",")
                    if (not 1 <= len(symbols) <= len(CALENDAR_SOURCES)
                            or len(set(symbols)) != len(symbols) or any(symbol not in CALENDAR_SOURCES for symbol in symbols)):
                        raise ValueError()
                    if service.issuer_calendar is None:
                        self.send_json(404, {"error": "Issuer reporting calendars are not configured."})
                    else:
                        self.send_json(200, service.issuer_calendar.schedule(symbols))
                    return
                if target.path == "/owner/v1/issuer-news":
                    if set(values) != {"symbols"} or len(values["symbols"]) != 1:
                        raise ValueError()
                    symbols = values["symbols"][0].split(",")
                    if (not 1 <= len(symbols) <= len(ISSUER_NEWS_SOURCES)
                            or len(set(symbols)) != len(symbols) or any(symbol not in ISSUER_NEWS_SOURCES for symbol in symbols)):
                        raise ValueError()
                    if service.issuer_news is None:
                        self.send_json(404, {"error": "Issuer headlines are not configured."})
                    else:
                        self.send_json(200, service.issuer_news.headlines(symbols))
                    return
                if target.path == "/owner/v1/filings":
                    if set(values) != {"symbols"} or len(values["symbols"]) != 1:
                        raise ValueError()
                    symbols = values["symbols"][0].split(",")
                    if not 1 <= len(symbols) <= 5 or len(set(symbols)) != len(symbols) or any(s not in COMPANY_BY_SYMBOL for s in symbols):
                        raise ValueError()
                    try:
                        self.send_json(200, service.filings(symbols))
                    except FilingCheckUnavailable:
                        self.send_json(503, {"error": "Filing checks are not configured. Stored research remains available."})
                    except FilingCheckBusy:
                        self.send_json(503, {"error": "A filing check is already running. Try again after it finishes."}, retry_after=1)
                    except Exception:
                        self.send_json(503, {"error": "Filing metadata could not be checked. Nothing was replaced with research or samples."})
                    return
                if target.path == "/owner/v1/financials":
                    if (set(values) not in ({"symbol"}, {"symbol", "history"}) or len(values["symbol"]) != 1
                            or values["symbol"][0] not in COMPANY_BY_SYMBOL
                            or ("history" in values and values["history"] != ["extended"])):
                        raise ValueError()
                    try:
                        peer_earnings = self.headers.get_all("Kea-Earnings-Archive", []) == ["2"]
                        microsoft_earnings = self.headers.get_all("Kea-Microsoft-Earnings", []) == ["1"]
                        revenue_mix = self.headers.get_all("Kea-Revenue-Breakdown", []) == ["2"]
                        expanded_revenue_mix = self.headers.get_all("Kea-Company-Revenue-Mix", []) == ["3"]
                        deep = self.headers.get_all("Kea-Financial-History", []) == ["2"]
                        self.send_json(200, service.financials(values["symbol"][0], extended="history" in values,
                                                               peer_earnings=peer_earnings, microsoft_earnings=microsoft_earnings, revenue_mix=revenue_mix,
                                                               expanded_revenue_mix=expanded_revenue_mix, deep=deep))
                    except FinancialHistoryBusy:
                        self.send_json(503, {"error": "Financial history is busy. Try again shortly."}, retry_after=1)
                    except Exception:
                        self.send_json(503, {"error": "SEC financial history is temporarily unavailable."})
                    return
                if target.path == "/owner/v1/quarter-report":
                    if values != {"symbol": ["TSM"]}:
                        raise ValueError()
                    try:
                        self.send_json(200, service.quarter_report())
                    except QuarterReportBusy:
                        self.send_json(503, {"error": "The quarter report is loading. Try again shortly."}, retry_after=1)
                    except Exception:
                        self.send_json(503, {"error": "The SEC quarter report is temporarily unavailable."})
                    return
                if target.path == "/owner/v1/annual-report":
                    if values != {"symbol": ["ANT"]}:
                        raise ValueError()
                    try:
                        self.send_json(200, service.annual_report())
                    except Exception:
                        self.send_json(503, {"error": "The SEC annual prospectus report could not be verified."})
                    return
                if target.path == "/owner/v1/prospectus-financials":
                    if values != {"symbol": ["ANT"]}:
                        raise ValueError()
                    try:
                        self.send_json(200, service.quarterly_prospectus())
                    except (OSError, ValueError, TypeError):
                        self.send_json(503, {"error": "The SEC quarterly prospectus report could not be verified."})
                    return
                required = {"symbol"} if target.path.endswith("/drafts") else {"symbol", "version_id"}
                if set(values) != required or any(len(value) != 1 for value in values.values()) or values["symbol"][0] not in COMPANY_BY_SYMBOL:
                    raise ValueError()
                symbol = values["symbol"][0]
                identifier = None if target.path.endswith("/drafts") else _version_id(values["version_id"][0])
            except ValueError:
                self.send_json(400, {"error": "The private inspection request is invalid."})
                return
            try:
                payload = service.drafts(symbol) if identifier is None else service.draft(symbol, identifier)
                self.send_json(200, payload)
            except OwnerUnavailable:
                self.send_json(404, {"error": "This private draft is unavailable.", "action": "open_company_sources"})
            except Exception:
                self.send_json(503, {"error": "Private research could not be verified; retry or inspect company sources."})

        def do_POST(self):
            self.send_json(405, {"error": "Private inspection is read-only."})

    return Handler


def make_server(server_address, service, *, token, limiter=None, request_policy=None, maximum_request_body_bytes=0):
    """Shared loopback owner-server construction; no generation/write capability.

    A custom limiter remains injectable for deterministic tests/operator bounds.
    Handler authentication, framing and bounded worker defaults are unchanged.
    """
    return BoundedHTTPServer(server_address, make_handler(service, token=token, limiter=limiter,
                             request_policy=request_policy, maximum_request_body_bytes=maximum_request_body_bytes))


def main(argv=None):
    """Run the standalone read-only owner server on loopback.

    Needs `--owner-inspection`, OWNER_RESEARCH_TOKEN (64 hex) and an existing
    database (never created or migrated). SEC-backed capabilities are enabled only
    by their flags and need a descriptive SEC_USER_AGENT. Market, brokerage,
    listing and analyst capabilities are only wired by assistant_runtime.
    """
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", type=Path, required=True)
    parser.add_argument("--owner-inspection", action="store_true", help="Explicitly enable privileged private owner inspection; grants no public display permission")
    parser.add_argument("--host", choices=["127.0.0.1", "localhost"], default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8788)
    parser.add_argument("--https-origin", metavar="ORIGIN",
                        help="Exact external HTTPS origin of an existing private TLS proxy; the server still binds only to loopback")
    parser.add_argument("--enable-filing-checks", action="store_true", help="Explicitly allow manual bounded SEC metadata checks using server-side SEC_USER_AGENT; no source-body or model calls")
    parser.add_argument("--enable-financial-history", action="store_true",
                        help="Read public SEC Company Facts using server-side SEC_USER_AGENT")
    parser.add_argument("--enable-quarter-report", action="store_true",
                        help="Read the public TSM interim statement using server-side SEC_USER_AGENT")
    parser.add_argument("--annual-report-directory", type=Path,
                        help="Read an explicitly prepared ANT receipt from this canonical private directory")
    args = parser.parse_args(argv)
    if not args.owner_inspection or not 1 <= args.port <= 65535:
        parser.error("Explicit --owner-inspection and a valid loopback port are required.")
    token = os.environ.get(TOKEN_ENV, "")
    if not _TOKEN.fullmatch(token):
        parser.error("Set the dedicated OWNER_RESEARCH_TOKEN to 64 hexadecimal characters; never reuse a provider credential.")
    try:
        policy = None if args.https_origin is None else PrivateHTTPSOriginPolicy((args.https_origin,))
    except ValueError as exc:
        parser.error(str(exc))
    try:
        with PilotStore(args.database, read_only=True):
            pass
    except Exception:
        parser.error("Open an existing compatible local database; no database was created or migrated.")
    checker = financial_history = quarter_report = None
    if args.enable_filing_checks or args.enable_financial_history or args.enable_quarter_report:
        from .research_api import SECClient, validate_user_agent
        try:
            contact = validate_user_agent(os.environ.get("SEC_USER_AGENT", ""))
        except Exception:
            parser.error("SEC reads require a genuine descriptive server-side SEC_USER_AGENT.")
        sec_client = SECClient(user_agent=contact)
        if args.enable_filing_checks:
            checker = OwnerFilingChecker(sec_client,
                source_basis="Explicit operator-configured private SEC filing metadata inspection; no source-body, model or excerpt-display grant.")
        if args.enable_financial_history:
            financial_history = OwnerFinancialHistory(sec_client)
        if args.enable_quarter_report:
            from .documents import DocumentClient
            quarter_report = OwnerQuarterReport(sec_client, DocumentClient(contact, throttle=sec_client.throttle))
    annual_report = None if args.annual_report_directory is None else OwnerAnnualReport(args.annual_report_directory)
    service = OwnerResearchService(DatabaseOwnerReader(args.database), owner_inspection=True,
                                  filing_checker=checker, financial_history=financial_history,
                                  quarter_report=quarter_report, annual_report=annual_report)
    server = make_server((args.host, args.port), service, token=token, request_policy=policy)
    access = "private HTTPS proxy origin required" if policy else "loopback origin required"
    print(f"Private owner inspection listening on http://{args.host}:{args.port} ({access}); "
          f"filing checks {'enabled' if checker else 'disabled'}, "
          f"financial history {'enabled' if financial_history else 'disabled'}, "
          f"quarter report {'enabled' if quarter_report else 'disabled'}, "
          f"annual report {'enabled' if annual_report else 'disabled'}, no generation or publication.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
