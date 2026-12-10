"""Exact annual DCF inputs from verified issuer Company Facts.

Design: docs/design/company-research.md
"""

from datetime import date
from decimal import Decimal, localcontext
from hashlib import sha256
import json

from .financial_history import _cash_flow_statements, _concept_rows, _exact_number, _filing_key
from .market_history import SEC_FACTS_BASE
from .research_api import MAX_COMPANY_FACTS_BYTES


VALUATION_REFERENCE_ROUTE = "/owner/v1/valuation-reference"
_SUPPORTED = {
    "0000320193": {"commercial_paper": "CommercialPaper"},
    "0001045810": {},
    "0000789019": {},
    # Alphabet reports face value in the debt note. Reconcile it to both carrying amounts.
    "0001652044": {"commercial_paper": "CommercialPaper",
                   "term_debt_adjustment": "DebtInstrumentUnamortizedDiscountPremiumAndDebtIssuanceCostsNet"},
}
_FIELDS = {
    "cash_equivalents": "CashAndCashEquivalentsAtCarryingValue",
    "term_debt_current": "LongTermDebtCurrent",
    "term_debt_noncurrent": "LongTermDebtNoncurrent",
    "term_debt": "LongTermDebt",
}


def _value(concepts, tag, unit, *, key, day, start=None):
    values = set()
    for row in _concept_rows(concepts, tag, unit):
        if _filing_key(row) != key or row.get("end") != day or row.get("start") != start:
            continue
        value = _exact_number(row.get("val"))
        if value is not None:
            values.add(Decimal(value))
    return next(iter(values)) if len(values) == 1 else None


def valuation_reference(archive, company, *, now):
    """Build sec-valuation-reference-v1: annual DCF inputs from the latest 10-K in Company Facts.

    Only supported issuers are covered ('not_covered' otherwise). The 10-K must
    span 350-380 days, be US GAAP and end within 550 days of `now`, or status
    is 'unavailable'.
    """
    cik, symbol = company["cik"], company["symbol"]
    reply = {"schema_version": "sec-valuation-reference-v1", "symbol": symbol, "cik": cik,
             "status": "not_covered", "report": None}
    if cik not in _SUPPORTED:
        return reply
    reply["status"] = "unavailable"
    if archive is None or (retained := archive.latest_snapshot(cik, now)) is None:
        return reply
    header, raw = retained
    if (header["source_url"] != f"{SEC_FACTS_BASE}{cik}.json" or not 0 < len(raw) <= MAX_COMPANY_FACTS_BYTES
            or sha256(raw).hexdigest() != header["raw_sha256"]):
        return reply
    facts = json.loads(raw, parse_float=Decimal)["facts"]
    reports = _cash_flow_statements(facts, cik, now[:10], currency="USD")["annual"]
    if not reports:
        return reply
    report = reports[0]
    day = report["period_end"]
    span = (date.fromisoformat(day) - date.fromisoformat(report["period_start"])).days + 1
    if (report["form"] != "10-K" or report["accounting_basis"] != "US GAAP" or not 350 <= span <= 380
            or not report["filed_at"] <= header["retrieved_at"][:10] <= now[:10]
            or (date.fromisoformat(now[:10]) - date.fromisoformat(day)).days > 550):
        return reply
    key = report["accession"], report["form"], report["filed_at"]
    gaap = facts.get("us-gaap", {})
    fields = _FIELDS | _SUPPORTED[cik]
    amounts = {name: _value(gaap, tag, "USD", key=key, day=day) for name, tag in fields.items()}
    common_shares = _value(gaap, "CommonStockSharesOutstanding", "shares", key=key, day=day)
    operating = report["values"].get("operating")
    capex = report["values"].get("capital_expenditure")
    outlay_basis = "property_and_equipment"
    if cik == "0001045810":
        outlay = _value(gaap, "PaymentsToAcquireProductiveAssets", "USD", key=key, day=day, start=report["period_start"])
        capex = format(outlay, "f") if outlay is not None and outlay >= 0 else None
        outlay_basis = "productive_assets"
    if (any(value is None or (name != "term_debt_adjustment" and value < 0) for name, value in amounts.items())
            or common_shares is None or common_shares <= 0
            or common_shares % 1 != 0 or operating is None or capex is None):
        return reply
    with localcontext() as calculation:
        calculation.prec = 46
        carrying_debt = amounts["term_debt_current"] + amounts["term_debt_noncurrent"]
        if carrying_debt != amounts["term_debt"] + amounts.get("term_debt_adjustment", 0):
            return reply
        net_debt = carrying_debt + amounts.get("commercial_paper", 0) - amounts["cash_equivalents"]
        free_cash_flow = Decimal(operating) - Decimal(capex)
    derived = {"common_shares": common_shares, "net_debt_proxy": net_debt, "free_cash_flow_proxy": free_cash_flow}
    return {**reply, "status": "available", "report": {
        **{name: report[name] for name in ("form", "period_start", "period_end", "filed_at", "accession", "filing_url", "unit", "accounting_basis")},
        "retrieved_at": header["retrieved_at"], "source_sha256": header["raw_sha256"],
        "operating_cash_flow": operating, "capital_expenditure": capex, "outlay_basis": outlay_basis,
        "commercial_paper": None,
        **{name: format(value, "f") for name, value in (amounts | derived).items()},
    }}
