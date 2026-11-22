"""Bounded, source-linked whole-issuer financial history from SEC Company Facts."""
from copy import deepcopy
from dataclasses import dataclass
from datetime import date
from decimal import Decimal, DecimalException
import json
import re
import threading

from .research_api import (
    CACHE_TTL_SECONDS, COMPANY_BY_SYMBOL, ResearchError, SECNotFound,
    company_facts_url, filing_url, utc_now, valid_filing_date, valid_iso_timestamp,
)


SCHEMA = "financial-history-v1"
SOURCE_DEADLINE_SECONDS = 12.0
MAX_IN_FLIGHT = 2
ANNUAL_LIMIT = 5
QUARTERLY_LIMIT = 8
_ACCESSION = re.compile(r"[0-9]{10}-[0-9]{2}-[0-9]{6}\Z")
_ANNUAL_FORMS = {"10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"}
_QUARTERLY_FORMS = {"10-Q", "10-Q/A"}
_BASIS = {"us-gaap": "US GAAP", "ifrs-full": "IFRS"}
_PRESENTATION_CURRENCY = {"0001046179": "TWD"}


@dataclass(frozen=True)
class Metric:
    identifier: str
    label: str
    us_gaap: tuple[str, ...]
    ifrs: tuple[str, ...]


METRICS = (
    Metric("revenue", "Revenue", (
        "RevenueFromContractWithCustomerExcludingAssessedTax", "SalesRevenueNet", "Revenues"
    ), ("Revenue",)),
    Metric("operating_income", "Operating income", ("OperatingIncomeLoss",), ("ProfitLossFromOperatingActivities",)),
    Metric("net_income", "Net income", ("NetIncomeLoss", "ProfitLoss"), ("ProfitLoss",)),
    Metric("operating_cash_flow", "Operating cash flow", (
        "NetCashProvidedByUsedInOperatingActivities",
    ), ("CashFlowsFromUsedInOperatingActivities",)),
)


class FinancialHistoryBusy(ValueError):
    """A request for this issuer or both available acquisition slots is in flight."""


class FinancialHistoryUnavailable(ValueError):
    """The endpoint has no configured source or could not verify that source."""


def _exact_number(value):
    # Keep original decimal precision within bounds the native reader can handle.
    if type(value) not in (int, Decimal):
        return None
    number = Decimal(value)
    if not number.is_finite() or not -8 <= number.as_tuple().exponent <= 25 or number.adjusted() > 25:
        return None
    return format(number, "f")


def _point(raw, cik, as_of):
    if not isinstance(raw, dict):
        return None
    start, end, filed = (raw.get(key) for key in ("start", "end", "filed"))
    form, accession = raw.get("form"), raw.get("accn")
    if (not all(valid_filing_date(value) for value in (start, end, filed))
            or not start < end <= filed <= as_of
            or not isinstance(form, str)
            or not isinstance(accession, str) or not _ACCESSION.fullmatch(accession)):
        return None
    days = (date.fromisoformat(end) - date.fromisoformat(start)).days + 1
    # Use actual duration, not SEC fy/fp/frame labels from later comparison filings.
    if form in _ANNUAL_FORMS and 350 <= days <= 380:
        period = "annual"
    elif form in _QUARTERLY_FORMS and 77 <= days <= 105:
        period = "quarterly"
    else:
        return None
    value = _exact_number(raw.get("val"))
    if value is None:
        return None
    return period, {
        "value": value, "period_start": start, "period_end": end,
        "form": form, "filed_at": filed, "accession": accession,
        "filing_url": filing_url(cik, accession, f"{accession}-index.html"),
    }


def _latest_points(rows, cik, as_of):
    groups = {"annual": {}, "quarterly": {}}
    for raw in rows:
        candidate = _point(raw, cik, as_of)
        if candidate is None:
            continue
        period, point = candidate
        groups[period].setdefault(point["period_end"], []).append(point)
    retained = {}
    for period, limit in (("annual", ANNUAL_LIMIT), ("quarterly", QUARTERLY_LIMIT)):
        points = []
        for end in sorted(groups[period], reverse=True):
            group = groups[period][end]
            last_filed = max(point["filed_at"] for point in group)
            latest = [point for point in group if point["filed_at"] == last_filed]
            # Same-date conflicting disclosures have no defensible ordering here.
            if len({(point["period_start"], Decimal(point["value"])) for point in latest}) != 1:
                continue
            points.append(max(latest, key=lambda point: point["accession"]))
            if len(points) == limit:
                break
        retained[period] = points
    return retained


def _metric_history(metric, facts, cik, as_of):
    record = {
        "id": metric.identifier, "label": metric.label, "status": "unavailable", "accounting_basis": None,
        "taxonomy": None, "concept": None, "unit": None, "annual": [], "quarterly": [],
    }
    currency = _PRESENTATION_CURRENCY.get(cik, "USD")
    best = None
    for taxonomy, concepts in (("us-gaap", metric.us_gaap), ("ifrs-full", metric.ifrs)):
        taxonomy_data = facts.get(taxonomy)
        if not isinstance(taxonomy_data, dict):
            continue
        for concept in concepts:
            tagged = taxonomy_data.get(concept)
            units = tagged.get("units") if isinstance(tagged, dict) else None
            rows = units.get(currency) if isinstance(units, dict) else None
            if not isinstance(rows, list):
                continue
            series = _latest_points(rows, cik, as_of)
            latest_end = max((point["period_end"] for points in series.values() for point in points), default="")
            # Choose one recent taxonomy/concept/currency, never splice tag histories.
            if latest_end and (best is None or latest_end > best):
                record.update(status="available", accounting_basis=_BASIS[taxonomy], taxonomy=taxonomy,
                              concept=concept, unit=currency, **series)
                best = latest_end
    return record


def _projection(cik, raw, retrieved_at):
    facts = {}
    if raw is not None:
        if not valid_iso_timestamp(retrieved_at):
            raise FinancialHistoryUnavailable()
        try:
            payload = json.loads(raw, parse_float=Decimal)
            issuer = payload.get("cik")
            facts = payload.get("facts")
            if (type(issuer) is not int or issuer != int(cik)) and issuer not in (cik, str(int(cik))):
                raise FinancialHistoryUnavailable()
            if not isinstance(facts, dict):
                raise FinancialHistoryUnavailable()
        except (AttributeError, ValueError, RecursionError, DecimalException) as exc:
            raise FinancialHistoryUnavailable() from exc
    metrics = [_metric_history(metric, facts, cik, (retrieved_at or "")[:10]) for metric in METRICS]
    return {
        "schema_version": SCHEMA, "cik": cik,
        "status": "available" if any(metric["status"] == "available" for metric in metrics) else "unavailable",
        "source_url": company_facts_url(cik), "retrieved_at": retrieved_at, "metrics": metrics,
    }


class OwnerFinancialHistory:
    """Share the configured SEC client and bound live acquisitions on navigation."""
    def __init__(self, sec_client):
        self.client = sec_client
        self._lock = threading.Lock()
        self._cache = {}
        self._in_flight = set()

    def history(self, symbol):
        cik = COMPANY_BY_SYMBOL[symbol]["cik"]
        with self._lock:
            now = self.client.monotonic()
            if cik in self._cache:
                expires, cached = self._cache[cik]
                if now < expires:
                    return {"symbol": symbol, **deepcopy(cached)}
            if cik in self._in_flight or len(self._in_flight) >= MAX_IN_FLIGHT:
                raise FinancialHistoryBusy()
            self._in_flight.add(cik)
        try:
            try:
                raw = self.client.company_facts(cik, deadline=now + SOURCE_DEADLINE_SECONDS)
                retrieved = utc_now()
            except SECNotFound:
                raw, retrieved = None, None
            except ResearchError as exc:
                raise FinancialHistoryUnavailable() from exc
            record = _projection(cik, raw, retrieved)
            with self._lock:
                self._cache[cik] = (self.client.monotonic() + CACHE_TTL_SECONDS, record)
            return {"symbol": symbol, **deepcopy(record)}
        finally:
            with self._lock:
                self._in_flight.remove(cik)
