"""Extract TWD cash flows and matching consolidated revenue from a bound TSMC 20-F."""
from datetime import date
from decimal import Decimal
from html.parser import HTMLParser
import re
from xml.etree import ElementTree

from .documents import MAX_DOCUMENT_BYTES, FetchResponse, _decode_html
from .research_api import COMPANY_BY_SYMBOL, valid_filing_date, valid_iso_timestamp
from .source_documents import FilingIdentity, _stamp


_ISSUER = COMPANY_BY_SYMBOL["TSM"]["cik"]
TSM_FY2025 = FilingIdentity(_ISSUER, "0001628280-26-025362", "20-F", "tsm-20251231.htm", "2026-04-16")
TSM_FY2025_URL = TSM_FY2025.document_url(TSM_FY2025.primary_filename)
_INSTANCE = "http://www.xbrl.org/2003/instance"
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
_NUMBER = re.compile(r"(?:[0-9]{1,15}|[0-9]{1,3}(?:,[0-9]{3}){1,4})(?:\.[0-9]{1,6})?\Z", re.ASCII)
_CONTEXT = re.compile(r"<xbrli:context\b[^>]*>.*?</xbrli:context\s*>", re.DOTALL)
_UNIT = re.compile(r"<xbrli:unit\b[^>]*>.*?</xbrli:unit\s*>", re.DOTALL)


class TSMAnnualCashFlowError(ValueError):
    """The acquired 20-F cannot establish a consolidated TWD cash flow report."""


def _instance_elements(html, pattern):
    for match in pattern.finditer(html):
        try:
            node = ElementTree.fromstring(f'<root xmlns:xbrli="{_INSTANCE}">{match[0]}</root>')[0]
        except ElementTree.ParseError:
            continue  # Contexts using extra namespaces can contain dimensions.
        yield node


def _local_name(node):
    namespace = f"{{{_INSTANCE}}}"
    return node.tag[len(namespace):] if node.tag.startswith(namespace) else ""


def _contexts(html, fiscal_year):
    periods = {}
    seen = set()
    for node in _instance_elements(html, _CONTEXT):
        identifier = node.get("id")
        if not identifier:
            continue
        if identifier in seen:
            raise TSMAnnualCashFlowError("The filing repeats an XBRL context identifier.")
        seen.add(identifier)
        if [_local_name(child) for child in node] != ["entity", "period"]:
            continue
        entity, period = node
        if ([_local_name(child) for child in entity] != ["identifier"] or entity[0].text != _ISSUER
                or entity[0].get("scheme") != "http://www.sec.gov/CIK"):
            continue
        if [_local_name(child) for child in period] != ["startDate", "endDate"]:
            continue
        start, end = (child.text for child in period)
        if not valid_filing_date(start) or not valid_filing_date(end):
            continue
        year = date.fromisoformat(end).year
        if fiscal_year - 2 <= year <= fiscal_year and (start, end) == (f"{year}-01-01", f"{year}-12-31"):
            periods[identifier] = (start, end)
    return periods


def _currency_units(html):
    units = set()
    seen = set()
    for node in _instance_elements(html, _UNIT):
        identifier = node.get("id")
        if not identifier:
            continue
        if identifier in seen:
            raise TSMAnnualCashFlowError("The filing repeats an XBRL unit identifier.")
        seen.add(identifier)
        if [_local_name(child) for child in node] == ["measure"] and node[0].text == "iso4217:TWD":
            units.add(identifier)
    return units


class _CashFacts(HTMLParser):
    def __init__(self, contexts, units):
        super().__init__(convert_charrefs=True)
        self.contexts = contexts
        self.units = units
        self.amounts = {}
        self.candidate = None

    def handle_starttag(self, tag, attributes):
        if self.candidate is not None:
            self.candidate = None  # Supported facts carry a direct scalar value.
        if tag != "ix:nonfraction":
            return
        attrs = dict(attributes)
        field = _FIELDS.get(attrs.get("name"))
        period = self.contexts.get(attrs.get("contextref"))
        if (len(attrs) != len(attributes) or not field or not period or attrs.get("unitref") not in self.units
                or attrs.get("format") != "ixt:num-dot-decimal" or attrs.get("scale") not in {"0", "3", "6"}
                or attrs.get("sign") not in (None, "-") or "xsi:nil" in attrs
                or (field in _CASH_OUTLAYS and attrs.get("sign") == "-")):
            return
        self.candidate = field, period, attrs, []

    def handle_data(self, data):
        if self.candidate is not None:
            self.candidate[3].append(data)

    def handle_endtag(self, tag):
        if tag != "ix:nonfraction" or self.candidate is None:
            return
        field, period, attrs, fragments = self.candidate
        self.candidate = None
        displayed = "".join(fragments).strip()
        if not _NUMBER.fullmatch(displayed):
            return
        value = Decimal((attrs.get("sign") or "") + displayed.replace(",", ""))
        amount = value.scaleb(int(attrs["scale"]))
        self.amounts.setdefault(period, {}).setdefault(field, set()).add(amount)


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
            or f'xmlns:xbrli="{_INSTANCE}"' not in html[:8192]
            or 'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL"' not in html[:8192]
            or not re.search(r'xmlns:ifrs-full="https?://xbrl\.ifrs\.org/taxonomy/\d{4}-\d{2}-\d{2}/ifrs-full"', html[:8192])):
        raise TSMAnnualCashFlowError("The filing's report, taxonomy and currency namespaces could not be verified.")
    parser = _CashFacts(_contexts(html, fiscal_year), _currency_units(html))
    parser.feed(html)
    parser.close()
    reports = []
    for (start, end), fields in sorted(parser.amounts.items(), reverse=True):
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
