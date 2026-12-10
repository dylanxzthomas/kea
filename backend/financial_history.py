"""Bounded, source-linked whole-issuer financial history from SEC Company Facts.

Design: docs/design/company-research.md
"""
from contextlib import contextmanager
from copy import deepcopy
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from decimal import Decimal, DecimalException
import fcntl
from hashlib import sha256
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import stat
import threading

from .annual_revenue_mix import (
    EXPANDED_MIX_SYMBOLS, QUARTERLY_REVENUE_FILES, REVENUE_MIX_LAYOUTS, extract_annual_revenue_mix, extract_quarterly_revenue_mix,
)
from .research_api import (
    CACHE_TTL_SECONDS, COMPANY_BY_SYMBOL, MAX_COMPANY_FACTS_BYTES, ResearchError, SECNotFound,
    company_facts_url, filing_url, utc_now, valid_filing_date, valid_iso_timestamp,
)
from .documents import FetchResponse
from .nvda_annual_cash_flow import NVDA_FY2026, NVDA_FY2026_URL, extract_nvda_annual_cash_generation
from .owner_earnings_archive import OwnerEarningsArchive
from .tsm_annual_cash_flow import TSM_FY2025, TSM_FY2025_URL, extract_tsm_annual_cash_flow, tsm_valuation_inputs
from .tsm_earnings_outlook import TSM_EARNINGS_RELEASES, acquire_tsm_earnings, extract_tsm_earnings


SCHEMA = "financial-history-v1"
SOURCE_DEADLINE_SECONDS = 12.0
PREWARM_DEADLINE_SECONDS = 90.0
MAX_IN_FLIGHT = 2
ANNUAL_LIMIT = 5
QUARTERLY_LIMIT = 8
EXTENDED_ANNUAL_LIMIT = 10
EXTENDED_QUARTERLY_LIMIT = 20
DEEP_QUARTERLY_LIMIT = 40
_ACCESSION = re.compile(r"[0-9]{10}-[0-9]{2}-[0-9]{6}\Z")
_ANNUAL_FORMS = {"10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A"}
_QUARTERLY_FORMS = {"10-Q", "10-Q/A"}
_CURRENCY_CODE = re.compile(r"[A-Z]{3}\Z", re.ASCII)
_BASIS = {"us-gaap": "US GAAP", "ifrs-full": "IFRS"}
_PRESENTATION_CURRENCY = {"0001046179": "TWD"}
_RECEIPT_SCHEMA = "sec-company-facts-receipt-v1"
_TSM_CASH_FLOW_SLOT = "tsm-annual-cash-flow"
_NVDA_CASH_FLOW_SLOT = "nvda-fy2026-cash-generation"
_AAPL_REVENUE_MIX_SLOT = "aapl-fy2026-revenue-mix"
_GOOG_REVENUE_MIX_SLOT = "goog-fy2025-revenue-mix"
_REVENUE_MIX_SYMBOLS = {_AAPL_REVENUE_MIX_SLOT: "AAPL", _GOOG_REVENUE_MIX_SLOT: "GOOG",
                        **{f"{symbol.lower()}-annual-revenue-mix": symbol for symbol in EXPANDED_MIX_SYMBOLS}}
_QUARTERLY_MIX_SLOTS = {"aapl-fy2026-q4-revenue-mix": "AAPL", "goog-fy2026-q3-revenue-mix": "GOOG",
                        "nvda-fy2027-q3-revenue-mix": "NVDA", "tsm-fy2026-q3-revenue-mix": "TSM",
                        **{f"{symbol.lower()}-quarterly-revenue-mix": symbol for symbol in EXPANDED_MIX_SYMBOLS}}
_QUARTERLY_MIX_ISSUERS = {QUARTERLY_REVENUE_FILES[symbol][0].cik: slot
                          for slot, symbol in _QUARTERLY_MIX_SLOTS.items()}
_FILED_FINANCIALS = {
    _TSM_CASH_FLOW_SLOT: (TSM_FY2025.cik, TSM_FY2025_URL, "sec-tsm-annual-cash-flow-receipt-v1"),
    _NVDA_CASH_FLOW_SLOT: (NVDA_FY2026.cik, NVDA_FY2026_URL, "sec-nvda-fy2026-cash-generation-receipt-v1"),
    **{slot: (REVENUE_MIX_LAYOUTS[symbol].filing.cik, REVENUE_MIX_LAYOUTS[symbol].source_url, "sec-annual-revenue-mix-receipt-v1")
       for slot, symbol in _REVENUE_MIX_SYMBOLS.items()},
    **{slot: (filing.cik, url, "sec-quarterly-revenue-mix-receipt-v1")
       for slot, symbol in _QUARTERLY_MIX_SLOTS.items() for filing, url in (QUARTERLY_REVENUE_FILES[symbol],)},
    **{slot: (release.filing.cik, release.source_url, "sec-tsm-quarterly-earnings-receipt-v1")
       for slot, release in TSM_EARNINGS_RELEASES.items()},
}
_FILED_FIELDS = {
    TSM_FY2025.cik: (_TSM_CASH_FLOW_SLOT, {"filed_cash_flow_statements": "reports"}),
    NVDA_FY2026.cik: (_NVDA_CASH_FLOW_SLOT, {"issuer_free_cash_flow": "reports", "annual_revenue_mix": "revenue_mix"}),
    **{REVENUE_MIX_LAYOUTS[symbol].filing.cik: (slot, {"annual_revenue_mix": "revenue_mix"})
       for slot, symbol in _REVENUE_MIX_SYMBOLS.items()},
}
_MAX_HEADER_BYTES = 1024
_SHA256 = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
_UTC = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z\Z", re.ASCII)


@dataclass(frozen=True)
class Metric:
    """A displayed line item and the US GAAP / IFRS concepts tried for it, in priority order."""
    identifier: str
    label: str
    us_gaap: tuple[str, ...]
    ifrs: tuple[str, ...]
    per_share: bool = False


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

# The consolidated totals in these issuers' original income statements use a different
# standard tag. In particular, SoFi's contract revenue is only part of its net revenue.
US_GAAP_ISSUER_REVENUE = {
    "0001535527": "RevenueFromContractWithCustomerIncludingAssessedTax",
    "0001818874": "RevenuesNetOfInterestExpense",
    "0001878848": "Revenues",
    "0001568651": "Revenues",  # Oscar Health: the separate contract-revenue tag covers Other revenues.
    "0000927628": "Revenues",  # Capital One: this tag is total net interest and non-interest revenue.
}

# KLA's Form 10-Q for the quarter ended September 30, 2026 confirms that the
# June 11 split was ten-for-one and that its comparable figures were restated.
_KLA_SPLIT = ("0000319201", "2026-06-11")


def metric_concepts(metric, taxonomy, cik):
    """Return the concepts to read for a metric, honouring per-issuer revenue overrides (US GAAP only)."""
    if metric.identifier == "revenue" and cik in US_GAAP_ISSUER_REVENUE:
        return (US_GAAP_ISSUER_REVENUE[cik],) if taxonomy == "us-gaap" else ()
    return metric.us_gaap if taxonomy == "us-gaap" else metric.ifrs


def issuer_revenue_evidence(cik, metric):
    """Describe a per-issuer revenue override for the reader, or {} when the standard tags apply."""
    if metric != "revenue" or not (concept := US_GAAP_ISSUER_REVENUE.get(cik)):
        return {}
    evidence = {"revenue_concept": concept}
    if cik == "0000927628":
        evidence["revenue_net_of_interest"] = True
    return evidence


SUPPLEMENTAL_METRICS = (
    Metric("gross_profit", "Gross profit", ("GrossProfit",), ("GrossProfit",)),
    Metric("capital_expenditure", "Capital expenditure", ("PaymentsToAcquirePropertyPlantAndEquipment",), ()),
    Metric("diluted_eps", "Diluted EPS", ("EarningsPerShareDiluted",), (), per_share=True),
    Metric("dividend_per_share", "Dividends declared per share", ("CommonStockDividendsPerShareDeclared",), (), per_share=True),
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


def statement_currency(facts, cik, as_of, *, accession=None, metrics=METRICS):
    """Return the issuer's reporting currency code, or None when the newest period is ambiguous.

    Fixed for issuers in `_PRESENTATION_CURRENCY`; otherwise taken from the newest
    valid fact (optionally limited to one accession). Defaults to "USD" when no
    fact qualifies.
    """
    if cik in _PRESENTATION_CURRENCY:
        return _PRESENTATION_CURRENCY[cik]
    # Use currencies attached to verified financial statements for the newest period and filing.
    # SEC can include two currencies for the same period. A tie stays unresolved.
    latest = None
    options = set()
    for metric in metrics:
        for taxonomy in ("us-gaap", "ifrs-full"):
            group = facts.get(taxonomy)
            if not isinstance(group, dict):
                continue
            for concept in metric_concepts(metric, taxonomy, cik):
                tag = group.get(concept)
                units = tag.get("units") if isinstance(tag, dict) else None
                if not isinstance(units, dict):
                    continue
                for currency, rows in units.items():
                    if not _CURRENCY_CODE.fullmatch(currency) or not isinstance(rows, list):
                        continue
                    for row in rows:
                        if accession is not None and (not isinstance(row, dict) or row.get("accn") != accession):
                            continue
                        matched = _point(row, cik, as_of)
                        if matched is None:
                            continue
                        _, point = matched
                        timing = (point["period_end"], point["filed_at"])
                        if latest is None or timing > latest:
                            latest, options = timing, {currency}
                        elif timing == latest:
                            options.add(currency)
    if latest is None:
        return "USD"  # The readers still require an actual tagged USD value for every displayed line.
    return next(iter(options)) if len(options) == 1 else None


def _filed_comparison(current, rows, scope, cik, as_of):
    """Compare the same line item as reported in the same filing."""
    start, end = (date.fromisoformat(current[key]) for key in ("period_start", "period_end"))
    window_start, window_end = end - timedelta(days=381), end - timedelta(days=349)
    prior = {}
    for raw in rows:
        if (not isinstance(raw, dict) or raw.get("accn") != current["accession"]
                or raw.get("filed") != current["filed_at"] or raw.get("form") != current["form"]):
            continue
        matched = _point(raw, cik, as_of)
        if matched is None or matched[0] != scope:
            continue
        previous = matched[1]
        before_start, before_end = (date.fromisoformat(previous[key]) for key in ("period_start", "period_end"))
        if (window_start <= before_end <= window_end and 349 <= (start - before_start).days <= 381
                and abs((end - start).days - (before_end - before_start).days) <= 7):
            prior[(before_start, before_end, Decimal(previous["value"]))] = previous
    return next(iter(prior.values())) if len(prior) == 1 else None


def _latest_points(rows, cik, as_of):
    groups = {"annual": {}, "quarterly": {}}
    for raw in rows:
        candidate = _point(raw, cik, as_of)
        if candidate is None:
            continue
        period, point = candidate
        groups[period].setdefault(point["period_end"], []).append(point)
    retained = {}
    for period, limit in (("annual", EXTENDED_ANNUAL_LIMIT), ("quarterly", DEEP_QUARTERLY_LIMIT)):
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


def _metric_history(metric, facts, cik, as_of, *, accession=None, currency=None):
    record = {
        "id": metric.identifier, "label": metric.label, "status": "unavailable", "accounting_basis": None,
        "taxonomy": None, "concept": None, "unit": None, "annual": [], "quarterly": [],
    }
    currency = currency or _PRESENTATION_CURRENCY.get(cik, "USD")
    unit = f"{currency}/shares" if metric.per_share else currency
    best = None
    for taxonomy in _BASIS:
        taxonomy_data = facts.get(taxonomy)
        if not isinstance(taxonomy_data, dict):
            continue
        for concept in metric_concepts(metric, taxonomy, cik):
            tagged = taxonomy_data.get(concept)
            units = tagged.get("units") if isinstance(tagged, dict) else None
            rows = units.get(unit) if isinstance(units, dict) else None
            if not isinstance(rows, list):
                continue
            if accession is not None:
                rows = [item for item in rows if isinstance(item, dict) and item.get("accn") == accession]
            elif metric.per_share and cik == _KLA_SPLIT[0] and as_of >= _KLA_SPLIT[1]:
                # A chart needs one share basis. Each separately opened original filing
                # still shows its own published figures, including before the split.
                rows = [item for item in rows if isinstance(item, dict) and isinstance(item.get("filed"), str)
                        and item["filed"] >= _KLA_SPLIT[1]]
            series = _latest_points(rows, cik, as_of)
            latest_end = max((point["period_end"] for points in series.values() for point in points), default="")
            # Choose one recent taxonomy/concept/currency, never splice tag histories.
            if latest_end and (best is None or latest_end > best):
                record.update(status="available", accounting_basis=_BASIS[taxonomy], taxonomy=taxonomy,
                              concept=concept, unit=unit, **series)
                best = latest_end
    return record


# Each statement joins instant facts to the current reported period of its own filing.
# A 10-Q commonly repeats the preceding fiscal year-end. That comparative column is
# never a new quarter. Income-statement duration anchors establish the reporting date.
_BALANCE_TAGS = {
    "us-gaap": (
        ("cash", "CashAndCashEquivalentsAtCarryingValue"), ("assets", "Assets"),
        ("liabilities", "Liabilities"), ("equity", "StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest"),
        ("parent_equity", "StockholdersEquity"),
    ),
    "ifrs-full": (
        ("cash", "CashAndCashEquivalents"), ("assets", "Assets"), ("liabilities", "Liabilities"),
        ("equity", "Equity"), ("parent_equity", "EquityAttributableToOwnersOfParent"),
    ),
}


def _concept_rows(concepts, tag, currency):
    item = concepts.get(tag)
    units = item.get("units") if isinstance(item, dict) else None
    rows = units.get(currency) if isinstance(units, dict) else None
    return rows if isinstance(rows, list) else []


def _report_periods(taxonomy, concepts, currency, cik, as_of):
    anchors = {}
    for metric in METRICS[:3]:
        for tag in metric_concepts(metric, taxonomy, cik):
            for raw in _concept_rows(concepts, tag, currency):
                candidate = _point(raw, cik, as_of)
                if candidate:
                    period, point = candidate
                    key = (point["accession"], point["form"], point["filed_at"])
                    if point["period_end"] > anchors.get(key, ("", ""))[0]:
                        anchors[key] = point["period_end"], period
    return anchors


def _filing_key(raw):
    if isinstance(raw, dict):
        key = tuple(raw.get(k) for k in ("accn", "form", "filed"))
        if all(isinstance(value, str) for value in key):
            return key
    return None


def _balance_sheets(facts, cik, as_of, *, currency=None):
    currency = currency or _PRESENTATION_CURRENCY.get(cik, "USD")
    by_period = {"annual": {}, "quarterly": {}}
    for taxonomy, tags in _BALANCE_TAGS.items():
        concepts = facts.get(taxonomy)
        if not isinstance(concepts, dict):
            continue

        anchors = _report_periods(taxonomy, concepts, currency, cik, as_of)
        amounts = {}
        latest_instant = {}
        for field, tag in tags:
            for raw in _concept_rows(concepts, tag, currency):
                key = _filing_key(raw)
                if key not in anchors or "start" in raw:
                    continue
                end = raw.get("end")
                if not valid_filing_date(end) or end > key[2]:
                    continue
                latest_instant[key] = max(latest_instant.get(key, ""), end)
                if end != anchors[key][0]:
                    continue
                value = _exact_number(raw.get("val"))
                if value is not None:
                    amounts.setdefault(key, {}).setdefault(field, set()).add(Decimal(value))
        for (accession, form, filed), fields in amounts.items():
            end, period = anchors[(accession, form, filed)]
            if end != latest_instant[(accession, form, filed)]:
                continue
            values = {field: format(next(iter(vals)), "f") for field, vals in fields.items() if len(vals) == 1}
            if not values:
                continue
            report = {"as_of": end, "form": form, "filed_at": filed, "accession": accession,
                      "filing_url": filing_url(cik, accession, f"{accession}-index.html"),
                      "unit": currency, "accounting_basis": _BASIS[taxonomy], "values": values}
            by_period[period].setdefault(end, []).append(report)
    return _latest_statements(by_period)


def _latest_statements(by_period):
    result = {}
    for period, dates in by_period.items():
        retained = []
        for end in sorted(dates, reverse=True):
            latest_date = max(row["filed_at"] for row in dates[end])
            latest = [row for row in dates[end] if row["filed_at"] == latest_date]
            if all(row["values"] == latest[0]["values"] and row["accounting_basis"] == latest[0]["accounting_basis"]
                   and row.get("period_start") == latest[0].get("period_start") for row in latest):
                retained.append(max(latest, key=lambda row: row["accession"]))
        result[period] = retained[:EXTENDED_ANNUAL_LIMIT if period == "annual" else DEEP_QUARTERLY_LIMIT]
    return result


_CASH_FLOW_TAGS = {
    "us-gaap": (
        ("operating", "NetCashProvidedByUsedInOperatingActivities"),
        ("investing", "NetCashProvidedByUsedInInvestingActivities"),
        ("financing", "NetCashProvidedByUsedInFinancingActivities"),
        ("capital_expenditure", "PaymentsToAcquirePropertyPlantAndEquipment"),
        ("dividends_paid", "PaymentsOfDividends"),
        ("repurchases", "PaymentsForRepurchaseOfCommonStock"),
    ),
    "ifrs-full": (
        ("operating", "CashFlowsFromUsedInOperatingActivities"),
        ("investing", "CashFlowsFromUsedInInvestingActivities"),
        ("financing", "CashFlowsFromUsedInFinancingActivities"),
    ),
}
_CASH_OUTLAYS = {"capital_expenditure", "dividends_paid", "repurchases"}


def _cash_flow_statements(facts, cik, as_of, *, currency=None):
    currency = currency or _PRESENTATION_CURRENCY.get(cik, "USD")
    by_period = {"annual": {}, "quarterly": {}}
    for taxonomy, tags in _CASH_FLOW_TAGS.items():
        concepts = facts.get(taxonomy)
        if not isinstance(concepts, dict):
            continue
        anchors = _report_periods(taxonomy, concepts, currency, cik, as_of)
        amounts = {}
        for field, tag in tags:
            for raw in _concept_rows(concepts, tag, currency):
                key = _filing_key(raw)
                if key not in anchors:
                    continue
                end, period = anchors[key]
                start = raw.get("start")
                if raw.get("end") != end or not valid_filing_date(start) or start >= end:
                    continue
                days = (date.fromisoformat(end) - date.fromisoformat(start)).days + 1
                windows = ((350, 380),) if period == "annual" else ((77, 105), (168, 196), (259, 287))
                if not any(low <= days <= high for low, high in windows):
                    continue
                value = _exact_number(raw.get("val"))
                if value is not None:
                    amount = Decimal(value)
                    if field not in _CASH_OUTLAYS or amount >= 0:
                        amounts.setdefault(key, {}).setdefault(start, {}).setdefault(field, set()).add(amount)
        for (accession, form, filed), periods in amounts.items():
            end, period = anchors[(accession, form, filed)]
            # Prefer the longest interval with an unambiguous operating total. Align
            # the remaining lines to it without adding or differencing quarters.
            operating_starts = [start for start, fields in periods.items() if len(fields.get("operating", ())) == 1]
            start = min(operating_starts or periods)
            values = {field: format(next(iter(items)), "f") for field, items in periods[start].items() if len(items) == 1}
            if not values:
                continue
            report = {"period_start": start, "period_end": end, "form": form,
                      "filed_at": filed, "accession": accession,
                      "filing_url": filing_url(cik, accession, f"{accession}-index.html"),
                      "unit": currency, "accounting_basis": _BASIS[taxonomy], "values": values}
            by_period[period].setdefault(end, []).append(report)
    return _latest_statements(by_period)


def _window(record, extended, *, deep=False):
    if extended and deep:
        return record
    annual_limit = EXTENDED_ANNUAL_LIMIT if extended else ANNUAL_LIMIT
    quarterly_limit = EXTENDED_QUARTERLY_LIMIT if extended else QUARTERLY_LIMIT

    def short(series):
        return {**series, "annual": series["annual"][:annual_limit], "quarterly": series["quarterly"][:quarterly_limit]}

    limited = {**record, "metrics": [short(series) for series in record["metrics"]]}
    if "supplemental_metrics" in record:
        limited["supplemental_metrics"] = [short(series) for series in record["supplemental_metrics"]]
    for field in ("balance_sheets", "cash_flow_statements"):
        if field in record:
            limited[field] = short(record[field])
    return limited


def _reader_record(symbol, record, extended=False, *, deep=False):
    # Results are caller-owned. A client narrowing its view never mutates the cached full series.
    return {"symbol": symbol, **deepcopy(_window(record, extended, deep=deep))}


def _projection(cik, raw, retrieved_at, *, extended=False, deep=False):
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
    supplemental = [_metric_history(metric, facts, cik, (retrieved_at or "")[:10]) for metric in SUPPLEMENTAL_METRICS]
    supplemental = [metric for metric in supplemental if metric["status"] == "available"]
    balances = _balance_sheets(facts, cik, (retrieved_at or "")[:10])
    cash_flows = _cash_flow_statements(facts, cik, (retrieved_at or "")[:10])
    return _window({
        "schema_version": SCHEMA, "cik": cik,
        "status": "available" if any(metric["status"] == "available" for metric in metrics) else "unavailable",
        "source_url": company_facts_url(cik), "retrieved_at": retrieved_at, "metrics": metrics,
        **({"supplemental_metrics": supplemental} if supplemental else {}),
        **({"balance_sheets": balances} if any(balances.values()) else {}),
        **({"cash_flow_statements": cash_flows} if any(cash_flows.values()) else {}),
    }, extended, deep=deep)


def _receipt_clock(value):
    if not isinstance(value, str) or not _UTC.fullmatch(value):
        raise FinancialHistoryUnavailable()
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        raise FinancialHistoryUnavailable() from None


def _receipt_header(cik, source_url, retrieved_at, raw_sha256, *, now):
    filing = _FILED_FINANCIALS.get(cik)
    issuer, expected_url, schema = filing if filing else (cik, company_facts_url(cik), _RECEIPT_SCHEMA)
    if (source_url != expected_url or not isinstance(raw_sha256, str) or not _SHA256.fullmatch(raw_sha256)
            or _receipt_clock(retrieved_at) > _receipt_clock(now)):
        raise FinancialHistoryUnavailable()
    return {"schema": schema, "cik": issuer, "source_url": source_url,
            "retrieved_at": retrieved_at, "raw_sha256": raw_sha256}


def _header_line(header):
    def encoded(data):
        return json.dumps(data, sort_keys=True, separators=(",", ":")).encode("ascii")
    return encoded({**header, "header_sha256": sha256(encoded(header)).hexdigest()}) + b"\n"


def _verified_bytes(cik, raw, header):
    if (type(raw) is not bytes or not 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES
            or not hmac.compare_digest(sha256(raw).hexdigest(), header["raw_sha256"])):
        raise FinancialHistoryUnavailable()
    if cik in _FILED_FINANCIALS:
        response = FetchResponse(200, raw, header["source_url"])
        when = header["retrieved_at"]
        record = {"retrieved_at": when}
        try:
            if cik == _TSM_CASH_FLOW_SLOT:
                record["reports"] = extract_tsm_annual_cash_flow(response, filing=TSM_FY2025, fiscal_year=2025, retrieved_at=when)
                record["source_sha256"] = header["raw_sha256"]
                try:
                    if reference := tsm_valuation_inputs(response, record["reports"][0]):
                        record["valuation_inputs"] = reference
                except (ValueError, RecursionError):
                    pass
            elif cik == _NVDA_CASH_FLOW_SLOT:
                record["reports"] = extract_nvda_annual_cash_generation(response, retrieved_at=when)
                try:
                    record["revenue_mix"] = extract_annual_revenue_mix("NVDA", response, retrieved_at=when)
                except ValueError:
                    pass  # The two parts of the original filing have independent coverage.
            elif cik in _QUARTERLY_MIX_SLOTS:
                record["revenue_mix"] = extract_quarterly_revenue_mix(_QUARTERLY_MIX_SLOTS[cik], response, retrieved_at=when)
            elif cik in TSM_EARNINGS_RELEASES:
                record["earnings"] = extract_tsm_earnings(cik, response, retrieved_at=when)
            else:
                record["revenue_mix"] = extract_annual_revenue_mix(_REVENUE_MIX_SYMBOLS[cik], response, retrieved_at=when)
        except (ResearchError, ValueError, RecursionError) as exc:
            raise FinancialHistoryUnavailable() from exc
        return record
    projected = _projection(cik, raw, header["retrieved_at"], extended=True, deep=True)
    if projected["status"] != "available":
        raise FinancialHistoryUnavailable()
    return projected


def _receipt_identity(info):
    return (info.st_dev, info.st_ino, info.st_mtime_ns, info.st_ctime_ns, info.st_size,
            info.st_mode, info.st_uid, info.st_nlink)


class _FinancialReceipts:
    """One atomic, issuer-bound receipt per private cache slot."""
    def __init__(self, directory):
        self.directory = Path(directory)
        self._memo_lock = threading.Lock()
        self._memo = {}  # At most one verified projection per supported CIK.

    @contextmanager
    def _open_directory(self):
        if not self.directory.is_absolute() or self.directory.resolve() != self.directory:
            raise FinancialHistoryUnavailable()
        descriptor = os.open(self.directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            info = os.fstat(descriptor)
            if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
                raise FinancialHistoryUnavailable()
            yield descriptor
        finally:
            os.close(descriptor)

    @staticmethod
    def _name(cik):
        if cik in _FILED_FINANCIALS:
            return f"{cik}.receipt"
        return f"company-facts-{cik}.receipt"

    def _memoize(self, cik, identity, record):
        with self._memo_lock:
            self._memo[cik] = (identity, record)

    def _read(self, directory, cik, now, *, include_snapshot=False):
        try:
            descriptor = os.open(self._name(cik), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            with os.fdopen(descriptor, "rb") as stream:
                info = os.fstat(stream.fileno())
                if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1
                        or stat.S_IMODE(info.st_mode) != 0o400
                        or not 0 < info.st_size <= MAX_COMPANY_FACTS_BYTES + _MAX_HEADER_BYTES):
                    return None
                identity = _receipt_identity(info)
                with self._memo_lock:
                    memoized = self._memo.get(cik)
                if not include_snapshot and memoized is not None and memoized[0] == identity:
                    record = memoized[1]
                    return record if _receipt_clock(record["retrieved_at"]) <= _receipt_clock(now) else None
                line = stream.readline(_MAX_HEADER_BYTES + 1)
                if not line.endswith(b"\n") or len(line) > _MAX_HEADER_BYTES:
                    return None
                metadata = json.loads(line)
                header = _receipt_header(cik, metadata["source_url"], metadata["retrieved_at"], metadata["raw_sha256"], now=now)
                # Canonical re-encoding also rejects unknown and repeated fields.
                if line != _header_line(header):
                    return None
                raw = stream.read(MAX_COMPANY_FACTS_BYTES + 1)
                record = _verified_bytes(cik, raw, header)
                if _receipt_identity(os.fstat(stream.fileno())) != identity:
                    return None
                self._memoize(cik, identity, record)
                if include_snapshot:
                    return header, raw
                return record
        except (OSError, KeyError, TypeError, ValueError, RecursionError):
            return None

    def read(self, cik, now):
        """Return the verified retained record for a CIK or slot, or None if absent or invalid."""
        try:
            with self._open_directory() as directory:
                return self._read(directory, cik, now)
        except (OSError, RuntimeError, FinancialHistoryUnavailable):
            return None

    def company_facts_snapshot(self, cik, now):
        """Return the original validated public-source bytes for historical indexing."""
        if cik in _FILED_FINANCIALS:
            return None
        try:
            with self._open_directory() as directory:
                return self._read(directory, cik, now, include_snapshot=True)
        except (OSError, RuntimeError, FinancialHistoryUnavailable):
            return None

    def retain(self, cik, raw, header, record, now):
        """Atomically write a read-only receipt (header line + raw bytes) and return the kept record.

        Keeps the existing receipt when it is at least as new. Raises OSError
        (BlockingIOError) if another writer holds the directory lock.
        """
        with self._open_directory() as directory:
            # Serialize installs across the service and an explicit operator
            # prewarm without delaying a request on someone else's write.
            fcntl.flock(directory, fcntl.LOCK_EX | fcntl.LOCK_NB)
            previous = self._read(directory, cik, now)
            if previous is not None and previous["retrieved_at"] >= record["retrieved_at"]:
                return previous
            stage = "." + self._name(cik) + "." + secrets.token_hex(12)
            descriptor = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=directory)
            try:
                with os.fdopen(descriptor, "wb") as stream:
                    stream.write(_header_line(header))
                    stream.write(raw)
                    stream.flush()
                    os.fchmod(stream.fileno(), 0o400)
                    os.fsync(stream.fileno())
                    os.replace(stage, self._name(cik), src_dir_fd=directory, dst_dir_fd=directory)
                    os.fsync(directory)
                    identity = _receipt_identity(os.fstat(stream.fileno()))
                self._memoize(cik, identity, record)
            finally:
                try:
                    os.unlink(stage, dir_fd=directory)
                except FileNotFoundError:
                    pass
            return record


class OwnerFinancialHistory:
    """Bound cold SEC reads and serve retained figures while background work refreshes them."""
    def __init__(self, sec_client, *, receipt_dir=None, now=None, archive_lookup=None):
        self.client = sec_client
        self.now = now if now is not None else utc_now
        self._receipts = _FinancialReceipts(receipt_dir) if receipt_dir is not None else None
        self.earnings_archive = OwnerEarningsArchive(receipt_dir, now=self.now) if receipt_dir is not None else None
        self._archive_lookup = archive_lookup
        self._lock = threading.Lock()
        self._cache = {}
        self._in_flight = set()

    def _remember(self, cik, record):
        with self._lock:
            previous = self._cache.get(cik)
            if previous is not None:
                previous = previous[1]
                if (previous["status"] == "available" and
                        (record["status"] != "available" or previous["retrieved_at"] >= record["retrieved_at"])):
                    record = previous
            self._cache[cik] = (self.client.monotonic() + CACHE_TTL_SECONDS, record)
        return record

    def _fresh(self, cik):
        with self._lock:
            entry = self._cache.get(cik)
            return entry[1] if entry is not None and self.client.monotonic() < entry[0] else None

    def _fetch(self, cik, *, seconds):
        try:
            raw = self.client.company_facts(cik, deadline=self.client.monotonic() + seconds)
        except SECNotFound:
            return None, _projection(cik, None, None)
        except ResearchError as exc:
            raise FinancialHistoryUnavailable() from exc
        if type(raw) is not bytes or not 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES:
            raise FinancialHistoryUnavailable()
        return raw, _projection(cik, raw, self.now(), extended=True, deep=True)

    @contextmanager
    def _acquisition(self, cik):
        with self._lock:
            if cik in self._in_flight or len(self._in_flight) >= MAX_IN_FLIGHT:
                raise FinancialHistoryBusy()
            self._in_flight.add(cik)
        try:
            yield
        finally:
            with self._lock:
                self._in_flight.remove(cik)

    def _retain(self, cik, raw, record):
        if self._receipts is None:
            return record
        now = self.now()
        header = _receipt_header(cik, record["source_url"], record["retrieved_at"],
                                 sha256(raw).hexdigest(), now=now)
        try:
            return self._receipts.retain(cik, raw, header, record, now)
        except (OSError, RuntimeError) as exc:
            raise FinancialHistoryUnavailable() from exc

    def _present(self, symbol, record, extended=False, *, deep=False):
        result = _reader_record(symbol, record, extended, deep=deep)
        if self._receipts is not None:
            extra = _FILED_FIELDS.get(record["cik"])
            if extra is not None:
                slot, fields = extra
                receipt = self._receipts.read(slot, self.now())
                if receipt is not None:
                    result.update({field: deepcopy(receipt[key]) for field, key in fields.items() if key in receipt})
            slot = _QUARTERLY_MIX_ISSUERS.get(record["cik"])
            if slot is not None and (receipt := self._receipts.read(slot, self.now())) is not None:
                result["quarterly_revenue_mix"] = deepcopy(receipt["revenue_mix"])
            if symbol == "TSM":
                now = self.now()
                reports = [deepcopy(receipt["earnings"]) for slot in reversed(TSM_EARNINGS_RELEASES)
                           if (receipt := self._receipts.read(slot, now)) is not None]
                if reports:
                    result["tsm_earnings_releases"] = reports
        if self.earnings_archive is not None:
            releases = self.earnings_archive.releases(record["cik"])
            if releases:
                result["earnings_releases"] = releases
        return result

    def history(self, symbol, *, extended=False, deep=False):
        """Return the reader record for a symbol, fetching Company Facts only on a cold miss.

        Order: in-memory cache (CACHE_TTL_SECONDS), retained receipt, archive lookup,
        then a live SEC fetch bounded by SOURCE_DEADLINE_SECONDS. Raises
        FinancialHistoryBusy/Unavailable only when no earlier good record exists.
        """
        cik = COMPANY_BY_SYMBOL[symbol]["cik"]
        fresh = self._fresh(cik)
        if fresh is not None:
            return self._present(symbol, fresh, extended, deep=deep)
        with self._lock:
            entry = self._cache.get(cik)
        fallback = entry[1] if entry is not None and entry[1]["status"] == "available" else None
        now = self.now()
        stored = self._receipts.read(cik, now) if self._receipts is not None else None
        if stored is None and fallback is None and self._archive_lookup is not None:
            snapshot = self._archive_lookup(cik, now)
            if snapshot is not None:
                header, raw = snapshot
                try:
                    verified = _receipt_header(cik, **header, now=now)
                    stored = _verified_bytes(cik, raw, verified)
                except FinancialHistoryUnavailable:
                    pass
        if stored is not None or (self._receipts is not None and fallback is not None):
            record = self._remember(cik, stored if stored is not None else fallback)
            return self._present(symbol, record, extended, deep=deep)
        try:
            with self._acquisition(cik):
                record = self._fresh(cik)
                if record is None:
                    raw, record = self._fetch(cik, seconds=SOURCE_DEADLINE_SECONDS)
                    if record["status"] == "available":
                        try:
                            record = self._retain(cik, raw, record)
                        except FinancialHistoryUnavailable:
                            pass  # A disk fault cannot invalidate an acquired filing.
                    record = self._remember(cik, record)
        except (FinancialHistoryBusy, FinancialHistoryUnavailable):
            if fallback is None:
                raise
            record = self._remember(cik, fallback)
        return self._present(symbol, record, extended, deep=deep)

    def prewarm(self, symbol):
        """Refresh one issuer using the longer public-source deadline."""
        cik = COMPANY_BY_SYMBOL[symbol]["cik"]
        with self._acquisition(cik):
            raw, record = self._fetch(cik, seconds=PREWARM_DEADLINE_SECONDS)
            if record["status"] != "available":
                raise FinancialHistoryUnavailable()
            record = self._remember(cik, self._retain(cik, raw, record))
            return self._present(symbol, record)

    def import_verified(self, symbol, raw, *, source_url, retrieved_at, raw_sha256):
        """Install official SEC bytes from a caller's explicit trusted acquisition."""
        if self._receipts is None:
            raise FinancialHistoryUnavailable()
        cik = COMPANY_BY_SYMBOL[symbol]["cik"]
        now = self.now()
        header = _receipt_header(cik, source_url, retrieved_at, raw_sha256, now=now)
        record = _verified_bytes(cik, raw, header)
        try:
            record = self._receipts.retain(cik, raw, header, record, now)
        except (OSError, RuntimeError) as exc:
            raise FinancialHistoryUnavailable() from exc
        return self._present(symbol, self._remember(cik, record))

    def import_tsm_annual_cash_flow(self, raw, *, source_url, retrieved_at, raw_sha256):
        """Retain the checked primary 20-F separately from the Company Facts snapshot."""
        return self._import_filed_statement(_TSM_CASH_FLOW_SLOT, raw, source_url, retrieved_at, raw_sha256)["reports"]

    def retained_company_facts(self, cik, now):
        """Return the retained (header, raw bytes) Company Facts snapshot, or None."""
        return None if self._receipts is None else self._receipts.company_facts_snapshot(cik, now)

    def retained_tsm_annual(self):
        """Return the retained TSMC 20-F cash-flow reports and ADS valuation inputs, or None."""
        receipt = None if self._receipts is None else self._receipts.read(_TSM_CASH_FLOW_SLOT, self.now())
        if receipt is None:
            return None
        return {"reports": deepcopy(receipt["reports"]), "source_sha256": receipt["source_sha256"],
                "ads_reference": deepcopy(receipt.get("valuation_inputs"))}

    def tsm_valuation_reference(self):
        """Return TSMC's valuation reference payload; "unavailable" once the report is over 550 days old."""
        now = self.now()
        receipt = self._receipts.read(_TSM_CASH_FLOW_SLOT, now) if self._receipts is not None else None
        report = receipt.get("valuation_inputs") if receipt else None
        if report is not None and (date.fromisoformat(now[:10]) - date.fromisoformat(report["period_end"])).days > 550:
            report = None
        return {"schema_version": "sec-valuation-reference-v1", "symbol": "TSM", "cik": TSM_FY2025.cik,
                "status": "available" if report else "unavailable", "report": deepcopy(report)}

    def import_nvda_annual_cash_generation(self, raw, *, source_url, retrieved_at, raw_sha256):
        """Retain the original 10-K inputs for NVIDIA's separate non-GAAP measure."""
        return self._import_filed_statement(_NVDA_CASH_FLOW_SLOT, raw, source_url, retrieved_at, raw_sha256)["reports"]

    def import_annual_revenue_mix(self, symbol, raw, *, source_url, retrieved_at, raw_sha256):
        """Retain a bound original 10-K with a supported revenue breakdown."""
        layout = REVENUE_MIX_LAYOUTS.get(symbol)
        fields = _FILED_FIELDS.get(layout.filing.cik) if layout is not None else None
        if fields is None:
            raise FinancialHistoryUnavailable()
        slot = fields[0]
        record = self._import_filed_statement(slot, raw, source_url, retrieved_at, raw_sha256, required="revenue_mix")
        return record["revenue_mix"]

    def import_quarterly_revenue_mix(self, symbol, raw, *, source_url, retrieved_at, raw_sha256):
        """Retain a separate original report for the same quarter of two fiscal years."""
        filing = QUARTERLY_REVENUE_FILES.get(symbol)
        slot = _QUARTERLY_MIX_ISSUERS.get(filing[0].cik) if filing is not None else None
        if slot is None:
            raise FinancialHistoryUnavailable()
        record = self._import_filed_statement(slot, raw, source_url, retrieved_at, raw_sha256, required="revenue_mix")
        return record["revenue_mix"]

    def import_tsm_earnings_release(self, slot, raw, *, source_url, retrieved_at, raw_sha256):
        """Retain the original US-dollar earnings release with its period-specific guidance."""
        if slot not in TSM_EARNINGS_RELEASES:
            raise FinancialHistoryUnavailable()
        return self._import_filed_statement(slot, raw, source_url, retrieved_at, raw_sha256, required="earnings")["earnings"]

    def prewarm_tsm_earnings(self, documents):
        """Fill missing exact historical releases using the existing public SEC refresh."""
        if self._receipts is None or documents.throttle is not self.client.throttle:
            return
        for slot in reversed(TSM_EARNINGS_RELEASES):
            if self._receipts.read(slot, self.now()) is not None:
                continue
            try:
                response, retrieved_at = acquire_tsm_earnings(slot, documents)
                self.import_tsm_earnings_release(slot, response.body, source_url=response.final_url,
                                                 retrieved_at=retrieved_at, raw_sha256=sha256(response.body).hexdigest())
            except (ResearchError, ValueError, OSError, RecursionError):
                continue

    def _import_filed_statement(self, slot, raw, source_url, retrieved_at, raw_sha256, *, required="reports"):
        if self._receipts is None:
            raise FinancialHistoryUnavailable()
        now = self.now()
        header = _receipt_header(slot, source_url, retrieved_at, raw_sha256, now=now)
        record = _verified_bytes(slot, raw, header)
        if required not in record:
            raise FinancialHistoryUnavailable()
        try:
            retained = self._receipts.retain(slot, raw, header, record, now)
            if required not in retained:
                raise FinancialHistoryUnavailable()
            return deepcopy(retained)
        except (OSError, RuntimeError) as exc:
            raise FinancialHistoryUnavailable() from exc
