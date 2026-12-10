"""Extract TWD cash flows and matching consolidated revenue from a bound TSMC 20-F.

Design: docs/design/data-sources.md
"""
from datetime import date
from decimal import Decimal
from hashlib import sha256
import re

from .documents import MAX_DOCUMENT_BYTES, FetchResponse, _VisibleTextParser, _decode_html
from .inline_monetary_facts import INSTANCE, instant_facts, monetary_facts
from .research_api import COMPANY_BY_SYMBOL, valid_iso_timestamp
from .source_documents import FilingIdentity, _stamp


_ISSUER = COMPANY_BY_SYMBOL["TSM"]["cik"]
TSM_FY2025 = FilingIdentity(_ISSUER, "0001628280-26-025362", "20-F", "tsm-20251231.htm", "2026-04-16")
TSM_FY2025_URL = TSM_FY2025.document_url(TSM_FY2025.primary_filename)
_FIELDS = {
    "ifrs-full:RevenueFromContractsWithCustomers": "annual_revenue",
    "ifrs-full:CashFlowsFromUsedInOperatingActivities": "operating",
    "ifrs-full:CashFlowsFromUsedInInvestingActivities": "investing",
    "ifrs-full:CashFlowsFromUsedInFinancingActivities": "financing",
    "ifrs-full:PurchaseOfPropertyPlantAndEquipmentClassifiedAsInvestingActivities": "capital_expenditure",
    "ifrs-full:DividendsPaidClassifiedAsFinancingActivities": "dividends_paid",
}
_TOTALS = {"operating", "investing", "financing"}
_CASH_OUTLAYS = {"capital_expenditure", "dividends_paid"}
_BALANCE_FIELDS = {
    "ifrs-full:CashAndCashEquivalents": "cash_equivalents",
    "ifrs-full:CurrentBondsIssuedAndCurrentPortionOfNoncurrentBondsIssued": "current_bonds",
    "ifrs-full:NoncurrentPortionOfNoncurrentBondsIssued": "noncurrent_bonds",
    "ifrs-full:CurrentPortionOfLongtermBorrowings": "current_bank_loans",
    "ifrs-full:LongtermBorrowings": "noncurrent_bank_loans",
}


class TSMAnnualCashFlowError(ValueError):
    """The acquired 20-F cannot establish a consolidated TWD cash flow report."""


def extract_tsm_annual_cash_flow(response, *, filing: FilingIdentity, fiscal_year, retrieved_at):
    """Use exact dates, issuer, accounting tags and currency from the original filing."""
    if (not isinstance(filing, FilingIdentity) or filing.cik != _ISSUER or filing.form != "20-F"
            or type(fiscal_year) is not int or not 2009 <= fiscal_year <= 2099 or not valid_iso_timestamp(retrieved_at)
            or _stamp(filing.published_at, allow_date=True) > _stamp(retrieved_at)
            or _stamp(filing.published_at, allow_date=True).date() <= date(fiscal_year, 12, 31)):
        raise TSMAnnualCashFlowError("Select a current TSMC annual filing with its original publication and retrieval dates.")
    url = filing.document_url(filing.primary_filename)
    if (not isinstance(response, FetchResponse) or response.final_url != url or response.status != 200
            or response.content_encoding != "identity" or not isinstance(response.body, bytes)
            or not 0 < len(response.body) <= MAX_DOCUMENT_BYTES):
        raise TSMAnnualCashFlowError("The downloaded document did not match the selected filing.")
    html = _decode_html(response.body, response.content_type)
    if ('xmlns:iso4217="http://www.xbrl.org/2003/iso4217"' not in html[:8192]
            or f'xmlns:xbrli="{INSTANCE}"' not in html[:8192]
            or 'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL"' not in html[:8192]
            or not re.search(r'xmlns:ifrs-full="https?://xbrl\.ifrs\.org/taxonomy/\d{4}-\d{2}-\d{2}/ifrs-full"', html[:8192])):
        raise TSMAnnualCashFlowError("The filing's report, taxonomy and currency namespaces could not be verified.")
    periods = {(f"{year}-01-01", f"{year}-12-31") for year in range(fiscal_year - 2, fiscal_year + 1)}
    try:
        amounts = monetary_facts(html, issuer=_ISSUER, currency="TWD", periods=periods,
                                 fields=_FIELDS, outlays=_CASH_OUTLAYS, scales={"0", "3", "6"})
    except ValueError as exc:
        raise TSMAnnualCashFlowError(str(exc)) from exc
    reports = []
    for (start, end), fields in sorted(amounts.items(), reverse=True):
        values = {field: format(next(iter(amounts)), "f") for field, amounts in fields.items() if len(amounts) == 1}
        if _TOTALS <= values.keys():
            revenue = values.pop("annual_revenue", None)
            report = {"period_start": start, "period_end": end, "form": filing.form,
                      "filed_at": filing.published_at[:10], "accession": filing.accession,
                      "filing_url": filing.index_url, "document_url": url, "retrieved_at": retrieved_at,
                      "unit": "TWD", "accounting_basis": "IFRS", "values": values}
            if revenue is not None and Decimal(revenue) > 0:
                report["annual_revenue"] = revenue
            reports.append(report)
    if not reports or reports[0]["period_end"] != f"{fiscal_year}-12-31":
        raise TSMAnnualCashFlowError("The consolidated TWD operating, investing and financing totals could not be verified.")
    return reports


def tsm_valuation_inputs(response, report):
    """Derive an optional ADS valuation reference from the same verified original 20-F."""
    start, day = report["period_start"], report["period_end"]
    if ((start, day, report["accession"]) != ("2025-01-01", "2025-12-31", TSM_FY2025.accession)
            or response.final_url != TSM_FY2025_URL or "capital_expenditure" not in report["values"]):
        return None
    html = _decode_html(response.body, response.content_type)
    if not re.search(r'xmlns:dei="https?://xbrl\.sec\.gov/dei/\d{4}"', html[:8192]):
        return None
    balances = instant_facts(html, issuer=_ISSUER, measure="iso4217:TWD", day=day, fields=_BALANCE_FIELDS, scales={"0", "3", "6"})
    counts = instant_facts(html, issuer=_ISSUER, measure="xbrli:shares", day=day,
                           fields={"dei:EntityCommonStockSharesOutstanding": "common_shares"}, scales={"0"})
    if (set(balances) != set(_BALANCE_FIELDS.values()) or set(counts) != {"common_shares"}
            or any(len(amounts) != 1 for amounts in (balances | counts).values())):
        return None
    values = {key: next(iter(amounts)) for key, amounts in (balances | counts).items()}
    if (any(value < 0 for value in values.values()) or values["common_shares"] <= 0 or values["common_shares"] % 1 != 0):
        return None
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    text = " ".join(parser.visible_text().split())
    if not re.search(r"\beach ADS represents five \(5\) common shares\b", text, re.IGNORECASE):
        return None
    cash = values.pop("cash_equivalents")
    common = values.pop("common_shares").quantize(Decimal(1))
    current = values["current_bonds"] + values["current_bank_loans"]
    noncurrent = values["noncurrent_bonds"] + values["noncurrent_bank_loans"]
    operating, outlay = (Decimal(report["values"][key]) for key in ("operating", "capital_expenditure"))
    derived = {"operating_cash_flow": operating, "capital_expenditure": outlay,
               "cash_equivalents": cash, "common_shares": common, "term_debt_current": current,
               "term_debt_noncurrent": noncurrent, "term_debt": current + noncurrent,
               "net_debt_proxy": current + noncurrent - cash, "free_cash_flow_proxy": operating - outlay}
    return {
        **{key: report[key] for key in ("form", "period_start", "period_end", "filed_at", "accession", "filing_url",
                                        "unit", "accounting_basis", "retrieved_at")},
        "source_sha256": sha256(response.body).hexdigest(), "outlay_basis": "property_and_equipment",
        "ordinary_shares_per_ads": 5, "borrowings": {key: format(value, "f") for key, value in values.items()},
        **{key: format(value, "f") for key, value in derived.items()},
    }
