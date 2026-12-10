"""Source-linked trailing financials from one annual filing and like interim periods.

Design: docs/design/company-research.md
"""

from datetime import date, timedelta
from decimal import Decimal, localcontext
from hashlib import sha256
import json

from .financial_history import (
    METRICS, SUPPLEMENTAL_METRICS, _BASIS, _PRESENTATION_CURRENCY,
    _concept_rows, _exact_number, _filing_key, _point, issuer_revenue_evidence, metric_concepts,
)
from .market_history import SEC_FACTS_BASE
from .research_api import MAX_COMPANY_FACTS_BYTES


TRAILING_FINANCIALS_ROUTE = "/owner/v1/trailing-financials"
_ANNUAL = {"10-K", "20-F", "40-F"}
_INTERIM_WINDOWS = ((77, 105), (168, 196), (259, 287))
_METRICS = METRICS + tuple(metric for metric in SUPPLEMENTAL_METRICS
                           if metric.identifier in {"gross_profit", "capital_expenditure"})
_SOURCE_FIELDS = ("accession", "form", "filed_at", "period_start", "period_end", "filing_url")


def _latest_anchor(rows, cik, cutoff, forms, filing_lag):
    candidates = []
    for row in rows:
        parsed = _point(row, cik, cutoff)
        if parsed is None:
            continue
        _, point = parsed
        lag = date.fromisoformat(point["filed_at"]) - date.fromisoformat(point["period_end"])
        if point["form"] in forms and lag.days <= filing_lag:
            candidates.append(point)
    if not candidates:
        return None
    latest = max((point["period_end"], point["filed_at"]) for point in candidates)
    tied = [point for point in candidates if (point["period_end"], point["filed_at"]) == latest]
    signatures = {(row["accession"], row["form"], row["period_start"], Decimal(row["value"])) for row in tied}
    return tied[0] if len(signatures) == 1 else None


def _amounts(rows, filing, from_day, through_days):
    """Find unique values for exact periods within just the selected original filing."""
    key = tuple(filing[field] for field in ("accession", "form", "filed_at"))
    values = {}
    for row in rows:
        if _filing_key(row) != key or row.get("start") != from_day:
            continue
        end = row.get("end")
        if end not in through_days:
            continue
        amount = _exact_number(row.get("val"))
        if amount is not None:
            values[(end, Decimal(amount))] = amount
    return next(iter(values.items())) if len(values) == 1 else None


def _interim_periods(annual, quarterly, revenue_rows):
    year_open, year_close, quarter_end = map(date.fromisoformat,
                                            (annual["period_start"], annual["period_end"], quarterly["period_end"]))
    start = year_close + timedelta(days=1)
    length = (quarter_end - start).days + 1
    if not any(low <= length <= high for low, high in _INTERIM_WINDOWS):
        return None
    current = _amounts(revenue_rows, quarterly, start.isoformat(), {quarter_end.isoformat()})
    length_range = range(length - 7, length + 8)
    dates = {day.isoformat() for count in length_range
             if (day := year_open + timedelta(days=count - 1)) < year_close
             and 350 <= (quarter_end - day).days <= 380}
    previous = _amounts(revenue_rows, quarterly, year_open.isoformat(), dates)
    if current is None or previous is None:
        return None
    prior_end = date.fromisoformat(previous[0][0])
    return start.isoformat(), prior_end.isoformat(), (prior_end + timedelta(days=1)).isoformat()


def _metrics(concepts, taxonomy, unit, annual, interim, cik):
    result = []
    for metric in _METRICS:
        for tag in metric_concepts(metric, taxonomy, cik):
            rows = _concept_rows(concepts, tag, unit)
            baseline = _amounts(rows, annual, annual["period_start"], {annual["period_end"]})
            if baseline is None:
                continue
            annual_value = baseline[1]
            current_value, prior_value = None, None
            trailing = annual_value
            if interim is not None:
                quarterly, prior_end = interim
                current = _amounts(rows, quarterly, quarterly["period_start"], {quarterly["period_end"]})
                prior = _amounts(rows, quarterly, annual["period_start"], {prior_end})
                if current is None or prior is None:
                    continue
                current_value, prior_value = current[1], prior[1]
                with localcontext() as context:
                    context.prec = 46
                    trailing = _exact_number(Decimal(annual_value) + Decimal(current_value) - Decimal(prior_value))
                if trailing is None:
                    continue
            if metric.identifier in {"revenue", "capital_expenditure"}:
                amounts = [Decimal(value) for value in (annual_value, current_value, prior_value, trailing) if value is not None]
                if any(value < 0 for value in amounts) or (metric.identifier == "revenue" and min(amounts) <= 0):
                    continue
            evidence = issuer_revenue_evidence(cik, metric.identifier)
            evidence.pop("revenue_concept", None)  # This receipt already retains the source concept.
            result.append({"id": metric.identifier, "concept": tag, "annual": annual_value,
                           "current_ytd": current_value, "prior_ytd": prior_value, "trailing": trailing, **evidence})
            break
    return result


def trailing_financials(archive, company, *, now):
    """Build sec-trailing-financials-v1 from the newest retained Company Facts snapshot.

    Anchors on the latest annual report and, when newer, the latest 10-Q with
    its prior-year comparable period. Returns status 'unavailable' when the
    snapshot is missing, fails its hash check, or has no annual revenue.
    """
    cik, symbol = company["cik"], company["symbol"]
    unavailable = {"schema_version": "sec-trailing-financials-v1", "symbol": symbol, "cik": cik,
                   "status": "unavailable", "report": None}
    if archive is None or (snapshot := archive.latest_snapshot(cik, now)) is None:
        return unavailable
    header, raw = snapshot
    if (header["source_url"] != f"{SEC_FACTS_BASE}{cik}.json" or not 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES
            or sha256(raw).hexdigest() != header["raw_sha256"]):
        return unavailable
    unit = _PRESENTATION_CURRENCY.get(cik, "USD")
    cutoff = header["retrieved_at"][:10]
    facts = json.loads(raw, parse_float=Decimal)["facts"]
    anchors = []
    revenue = METRICS[0]
    for taxonomy in _BASIS:
        concepts = facts.get(taxonomy, {})
        for tag in metric_concepts(revenue, taxonomy, cik):
            rows = _concept_rows(concepts, tag, unit)
            annual = _latest_anchor(rows, cik, cutoff, _ANNUAL, 150)
            quarterly = _latest_anchor(rows, cik, cutoff, {"10-Q"}, 90)
            if annual is not None:
                newest = max(annual["period_end"], quarterly["period_end"] if quarterly else "")
                anchors.append((newest, taxonomy, rows, annual, quarterly))
    if not anchors:
        return unavailable
    _, taxonomy, revenue_rows, annual, quarterly = max(anchors, key=lambda entry: entry[0])
    start, end = annual["period_start"], annual["period_end"]
    interim, previous_end = None, None
    if quarterly is not None and quarterly["period_end"] > end:
        intervals = _interim_periods(annual, quarterly, revenue_rows)
        if intervals is None:
            return unavailable
        current_start, previous_end, start = intervals
        quarterly = {**quarterly, "period_start": current_start}
        interim = quarterly, previous_end
        end = quarterly["period_end"]
    if not 350 <= (date.fromisoformat(end) - date.fromisoformat(start)).days + 1 <= 380:
        return unavailable
    if (date.fromisoformat(now[:10]) - date.fromisoformat(end)).days > 550:
        return unavailable
    metrics = _metrics(facts[taxonomy], taxonomy, unit, annual, interim, cik)
    if not metrics or metrics[0]["id"] != "revenue":
        return unavailable
    return {**unavailable, "status": "available", "report": {
        "period_start": start, "period_end": end, "unit": unit, "accounting_basis": _BASIS[taxonomy],
        "method": "annual_plus_ytd" if interim is not None else "annual",
        "retrieved_at": header["retrieved_at"], "source_sha256": header["raw_sha256"],
        "annual_filing": {key: annual[key] for key in _SOURCE_FIELDS},
        "interim_filing": {key: quarterly[key] for key in _SOURCE_FIELDS} if interim is not None else None,
        "prior_ytd_end": previous_end, "metrics": metrics,
    }}
