"""Build an analyst's financial evidence from retained SEC filings, without fetching or spending.

Design: docs/design/analyst.md
"""

from datetime import date
from decimal import Decimal

from ..financial_history import (
    METRICS,
    _ANNUAL_FORMS,
    _BASIS,
    _QUARTERLY_FORMS,
    _concept_rows,
    _exact_number,
    _filing_key,
    _point,
    _receipt_clock,
    issuer_revenue_evidence,
    metric_concepts,
    statement_currency,
)
from ..market_history import _company_facts
from ..owner_trailing_financials import _amounts, _latest_anchor
from ..research_api import valid_filing_date
from .evidence import annual_ratios

ANALYST_EVIDENCE_ROUTE = "/owner/v1/listing-analyst-evidence"


# Each pair identifies US GAAP and IFRS tags, respectively.
_EXTRA_FLOWS = {
    "gross_profit": (("GrossProfit",), ("GrossProfit",)),
    "research_and_development": (("ResearchAndDevelopmentExpense",), ("ResearchAndDevelopmentExpense",)),
    "eps_diluted": (("EarningsPerShareDiluted",), ("DilutedEarningsLossPerShare",)),
    "diluted_shares": (("WeightedAverageNumberOfDilutedSharesOutstanding",), ("AdjustedWeightedAverageShares",)),
    "capital_expenditure": (("PaymentsToAcquirePropertyPlantAndEquipment", "PaymentsToAcquireProductiveAssets"),
                            ("PurchaseOfPropertyPlantAndEquipmentClassifiedAsInvestingActivities",)),
    "depreciation_and_amortization": (("DepreciationDepletionAndAmortization",), ("DepreciationAndAmortisationExpense",)),
    "stock_based_compensation": (("ShareBasedCompensation",), ()),
    "buybacks": (("PaymentsForRepurchaseOfCommonStock",), ("PaymentsToAcquireOrRedeemEntitysShares",)),
    "dividends_paid": (("PaymentsOfDividends",), ("DividendsPaidClassifiedAsFinancingActivities",)),
}
_BALANCES = {
    "total_assets": (("Assets",), ("Assets",)),
    "total_liabilities": (("Liabilities",), ("Liabilities",)),
    "equity": (("StockholdersEquity",), ("EquityAttributableToOwnersOfParent",)),
    "cash": (("CashAndCashEquivalentsAtCarryingValue",), ("CashAndCashEquivalents",)),
    "short_term_investments": (("MarketableSecuritiesCurrent", "ShortTermInvestments"), ()),
    "long_term_debt": (("LongTermDebtNoncurrent",), ("NoncurrentBorrowings",)),
    "current_debt": (("DebtCurrent", "LongTermDebtCurrent"), ("CurrentBorrowings",)),
    "receivables": (("AccountsReceivableNetCurrent",), ("CurrentTradeReceivables",)),
    "inventory": (("InventoryNet",), ("Inventories",)),
    "shares_outstanding": (("CommonStockSharesOutstanding",), ("NumberOfSharesOutstanding",)),
}
_REPORT_KEYS = ("period_start", "period_end", "form", "filed_at", "accession", "filing_url")


def _primary_reports(rows, cik, cutoff, forms, lag):
    """Retain each report's own current interval, excluding its older comparison columns."""
    by_period = {}
    for row in rows:
        if (parsed := _point(row, cik, cutoff)) is None:
            continue
        _, point = parsed
        if point["form"] in forms:
            by_period.setdefault(point["period_end"], []).append(row)
    return [anchor for group in by_period.values()
            if (anchor := _latest_anchor(group, cik, cutoff, forms, lag)) is not None]


def _instant(rows, filing, *, cover_shares=False):
    key = tuple(filing[field] for field in ("accession", "form", "filed_at"))
    candidates = {}
    for row in rows:
        if _filing_key(row) != key or row.get("start"):
            continue
        end = row.get("end")
        if not isinstance(end, str):
            continue
        if cover_shares:
            if not valid_filing_date(end) or not filing["period_end"] <= end <= filing["filed_at"]:
                continue
        elif end != filing["period_end"]:
            continue
        if (amount := _exact_number(row.get("val"))) is not None:
            candidates.setdefault(end, {})[Decimal(amount)] = amount
    if candidates:
        end = max(candidates)
        exact = candidates[end]
        if len(exact) == 1:
            return end, next(iter(exact.values()))
    return None


def _lines(facts, taxonomy, currency, cik, report, revenue_tag):
    side = 0 if taxonomy == "us-gaap" else 1
    concepts = facts[taxonomy]
    flows = {metric.identifier: metric_concepts(metric, taxonomy, cik) for metric in METRICS}
    flows.update({key: tags[side] for key, tags in _EXTRA_FLOWS.items()})
    flows["revenue"] = (revenue_tag,)
    values = {}
    for key, tags in flows.items():
        unit = {"diluted_shares": "shares", "eps_diluted": f"{currency}/shares"}.get(key, currency)
        for tag in tags:
            match = _amounts(_concept_rows(concepts, tag, unit), report, report["period_start"], {report["period_end"]})
            if match is None:
                continue
            _, amount = match
            if (key in {"revenue", "diluted_shares"} and Decimal(amount) <= 0
                    or key in {"capital_expenditure", "dividends_paid", "buybacks"} and Decimal(amount) < 0):
                continue
            values[key] = {"value": amount, "unit": unit, "taxonomy": taxonomy, "concept": tag}
            break
    return values


def _balance(facts, taxonomy, currency, report):
    side = 0 if taxonomy == "us-gaap" else 1
    values = {}
    for key, tags in _BALANCES.items():
        unit = "shares" if key == "shares_outstanding" else currency
        for tag in tags[side]:
            if match := _instant(_concept_rows(facts[taxonomy], tag, unit), report):
                end, amount = match
                if key != "shares_outstanding" or Decimal(amount) > 0:
                    values[key] = {"value": amount, "unit": unit, "taxonomy": taxonomy, "concept": tag, "as_of": end}
                    break
    if "shares_outstanding" not in values:
        tag = "EntityCommonStockSharesOutstanding"
        dei = facts.get("dei")
        rows = _concept_rows(dei, tag, "shares") if isinstance(dei, dict) else []
        if (match := _instant(rows, report, cover_shares=True)) and Decimal(match[1]) > 0:
            values["shares_outstanding"] = {"value": match[1], "unit": "shares", "taxonomy": "dei",
                                            "concept": tag, "as_of": match[0]}
    return values


def _report(facts, taxonomy, currency, cik, point, revenue_tag):
    return {**{key: point[key] for key in _REPORT_KEYS},
            "line_items": {**_lines(facts, taxonomy, currency, cik, point, revenue_tag),
                           **_balance(facts, taxonomy, currency, point)}}


def filing_evidence(archive, cik, *, now, retained_snapshot=None):
    """Choose a complete source version by fiscal coverage and verified observation time."""
    as_of = _receipt_clock(now)
    stored = None if archive is None else archive.latest_snapshot(cik, now)
    primary = None if retained_snapshot is None else retained_snapshot(cik, now)
    if primary == stored:
        primary = None
    available = (result for snapshot in (stored, primary)
                 if snapshot is not None and (result := _filing_evidence(snapshot, cik, now, as_of)) is not None)
    return max(available, default=None, key=lambda result: (
        result["latest_report"]["period_end"], result["latest_report"]["filed_at"], result["snapshot"]["retrieved_at"]
    ))


def _filing_evidence(snapshot, cik, now, as_of):
    """Build exact statement columns from one verified SEC snapshot."""
    if not isinstance(snapshot, tuple) or len(snapshot) != 2:
        return None
    header, raw = snapshot
    try:
        verified, facts = _company_facts(cik, raw, header["retrieved_at"])
        if any(header[key] != verified[key] for key in ("source_url", "raw_sha256")):
            return None
        seen = _receipt_clock(header["retrieved_at"])
    except (KeyError, TypeError, ValueError, RecursionError):
        return None
    if seen > as_of:
        return None
    cutoff = seen.date().isoformat()
    currency = statement_currency(facts, cik, cutoff, metrics=METRICS[:1])
    if currency is None:
        return None
    candidates = []
    for taxonomy in _BASIS:
        concepts = facts.get(taxonomy)
        if not isinstance(concepts, dict):
            continue
        for tag in metric_concepts(METRICS[0], taxonomy, cik):
            rows = _concept_rows(concepts, tag, currency)
            annual = [point for point in _primary_reports(rows, cik, cutoff, _ANNUAL_FORMS, 180)
                      if Decimal(point["value"]) > 0]
            if annual:
                candidates.append((max(point["period_end"] for point in annual), taxonomy, tag, rows, annual))
    if not candidates:
        return None

    _, taxonomy, revenue_tag, rows, annual = max(candidates, key=lambda candidate: candidate[0])
    annual.sort(key=lambda point: point["period_end"])
    reports = [_report(facts, taxonomy, currency, cik, point, revenue_tag) for point in annual[-10:]]
    interim_point = _latest_anchor(rows, cik, cutoff, _QUARTERLY_FORMS, 110)
    latest = reports[-1]
    if interim_point and interim_point["period_end"] > latest["period_end"]:
        interim = _report(facts, taxonomy, currency, cik, interim_point, revenue_tag)
        if "revenue" in interim["line_items"]:
            latest = interim

    values = [{"fiscal_year_end": report["period_end"], **{key: Decimal(line["value"])
               for key, line in report["line_items"].items()}} for report in reports]
    ratios = annual_ratios(values)
    for row, calculated in zip(values, ratios, strict=True):
        if row.get("current_debt") is None or row.get("long_term_debt") is None:
            calculated["total_debt"] = None
        if row.get("dividends_paid") is None or row.get("buybacks") is None:
            calculated["buybacks_plus_dividends"] = None
    for earlier, current in zip(ratios, ratios[1:]):
        gap = (date.fromisoformat(current["fiscal_year_end"]) - date.fromisoformat(earlier["fiscal_year_end"])).days
        if not 349 <= gap <= 381:
            current["revenue_growth"] = current["diluted_share_count_change"] = None
    return {
        "schema_version": "analyst-filing-evidence-v1", "cik": cik, "as_of": now, "currency": currency,
        "accounting_basis": _BASIS[taxonomy], "snapshot": verified, "revenue_concept": revenue_tag,
        "revenue_definition": issuer_revenue_evidence(cik, "revenue"),
        "annual": reports, "latest_report": latest,
        "calculated_annual": [{key: format(value, "f") if isinstance(value, Decimal) else value
                               for key, value in period.items()} for period in ratios],
    }
