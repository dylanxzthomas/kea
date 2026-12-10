"""Reconstruct NVIDIA's issuer-defined free cash flow from its FY2026 10-K.

Design: docs/design/data-sources.md
"""

from decimal import Decimal
import re

from .documents import MAX_DOCUMENT_BYTES, FetchResponse, _decode_html
from .inline_monetary_facts import INSTANCE, monetary_facts
from .research_api import COMPANY_BY_SYMBOL, valid_iso_timestamp
from .source_documents import FilingIdentity, _stamp


NVDA_FY2026 = FilingIdentity(COMPANY_BY_SYMBOL["NVDA"]["cik"], "0001045810-26-000021", "10-K",
                            "nvda-20260125.htm", "2026-02-25")
NVDA_FY2026_URL = NVDA_FY2026.document_url(NVDA_FY2026.primary_filename)
_PERIODS = {("2025-01-27", "2026-01-25"), ("2024-01-29", "2025-01-26"), ("2023-01-30", "2024-01-28")}
_PRINCIPAL = "financed_asset_principal"
_FIELDS = {
    "us-gaap:Revenues": "revenue",
    "us-gaap:NetCashProvidedByUsedInOperatingActivities": "operating_cash_flow",
    "us-gaap:PaymentsToAcquireProductiveAssets": "purchases_of_property_equipment_and_intangible_assets",
    "nvda:PaymentsForFinancedPropertyPlantAndEquipmentAndIntangibleAssetsFinancingActivities": _PRINCIPAL,
}
_REQUIRED = set(_FIELDS.values())
_OUTLAYS = _REQUIRED - {"revenue", "operating_cash_flow"}


def extract_nvda_annual_cash_generation(response, *, retrieved_at):
    """Require all four figures in the same consolidated USD interval and filing."""
    if (not isinstance(response, FetchResponse) or response.final_url != NVDA_FY2026_URL or response.status != 200
            or response.content_encoding != "identity" or not isinstance(response.body, bytes)
            or not 0 < len(response.body) <= MAX_DOCUMENT_BYTES or not valid_iso_timestamp(retrieved_at)
            or _stamp(retrieved_at) < _stamp(NVDA_FY2026.published_at, allow_date=True)):
        raise ValueError("The downloaded document or time did not match NVIDIA's FY2026 filing.")
    html = _decode_html(response.body, response.content_type)
    namespaces = html[:8192]
    if (any(namespace not in namespaces for namespace in (
            f'xmlns:xbrli="{INSTANCE}"', 'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL"',
            'xmlns:iso4217="http://www.xbrl.org/2003/iso4217"', 'xmlns:nvda="http://www.nvidia.com/20260125"'))
            or not re.search(r'xmlns:us-gaap="https?://fasb\.org/us-gaap/\d{4}"', namespaces)):
        raise ValueError("NVIDIA's filing taxonomy and currency namespaces could not be verified.")
    amounts = monetary_facts(html, issuer=NVDA_FY2026.cik, currency="USD", periods=_PERIODS, fields=_FIELDS,
                             outlays=_OUTLAYS, scales={"6"}, plain_fields={_PRINCIPAL})
    reports = []
    for (start, end), fields in sorted(amounts.items(), reverse=True):
        values = {field: next(iter(items)) for field, items in fields.items() if len(items) == 1}
        if values.keys() != _REQUIRED or values["revenue"] <= Decimal(0):
            continue
        reports.append({"period_start": start, "period_end": end, "form": NVDA_FY2026.form,
                        "filed_at": NVDA_FY2026.published_at, "accession": NVDA_FY2026.accession,
                        "source_url": NVDA_FY2026_URL, "retrieved_at": retrieved_at, "unit": "USD",
                        "method": "nvidia-free-cash-flow-fy2026", "values": {
                            field: format(value, "f") for field, value in values.items()
                        }})
    if not reports or reports[0]["period_end"] != "2026-01-25":
        raise ValueError("NVIDIA's latest audited annual revenue and three cash flow inputs could not be verified.")
    return reports
