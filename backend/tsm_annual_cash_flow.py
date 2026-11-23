"""Extract TWD cash flows and matching consolidated revenue from a bound TSMC 20-F."""
from datetime import date
from decimal import Decimal
import re

from .documents import MAX_DOCUMENT_BYTES, FetchResponse, _decode_html
from .inline_monetary_facts import INSTANCE, monetary_facts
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
