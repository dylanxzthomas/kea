"""Read reconciled revenue breakdowns from three bound original annual filings."""

from dataclasses import dataclass
from decimal import Decimal
import re

from .documents import FetchResponse, MAX_DOCUMENT_BYTES, _decode_html
from .inline_monetary_facts import DIMENSIONS, INSTANCE, monetary_facts
from .nvda_annual_cash_flow import NVDA_FY2026
from .source_documents import FilingIdentity, _stamp


_SALES = "us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax"
_REVENUE = "us-gaap:Revenues"
_HEDGING = "us-gaap:RevenueNotFromContractWithCustomer"
_PRODUCTS = "srt:ProductOrServiceAxis"


@dataclass(frozen=True)
class RevenueMixLayout:
    filing: FilingIdentity
    issuer_namespace: str
    axis: str
    kind: str
    periods: tuple[tuple[int, str, str], ...]
    components: tuple[tuple[str, str], ...]
    member_concept: str
    total_concept: str
    plain: frozenset[str] = frozenset()
    hedging: bool = False

    @property
    def source_url(self):
        return self.filing.document_url(self.filing.primary_filename)


REVENUE_MIX_LAYOUTS = {
    "NVDA": RevenueMixLayout(
        NVDA_FY2026, 'xmlns:nvda="http://www.nvidia.com/20260125"', _PRODUCTS, "end_markets",
        ((2026, "2025-01-27", "2026-01-25"), (2025, "2024-01-29", "2025-01-26"), (2024, "2023-01-30", "2024-01-28")),
        (("data_center", "nvda:DataCenterMember"), ("gaming", "nvda:GamingMember"),
         ("professional_visualization", "nvda:ProfessionalVisualizationMember"), ("automotive", "nvda:AutomotiveMember"),
         ("oem_and_other", "nvda:OEMAndOtherMember")), _REVENUE, _REVENUE, frozenset({"oem_and_other"}),
    ),
    "AAPL": RevenueMixLayout(
        FilingIdentity("0000320193", "0000320193-26-000026", "10-K", "aapl-20260926.htm", "2026-11-03"),
        'xmlns:aapl="http://www.apple.com/20260926"', _PRODUCTS, "products_and_services",
        ((2026, "2025-09-28", "2026-09-26"), (2025, "2024-09-29", "2025-09-27"), (2024, "2023-10-01", "2024-09-28")),
        (("iphone", "aapl:IPhoneMember"), ("mac", "aapl:MacMember"), ("ipad", "aapl:IPadMember"),
         ("wearables_home_accessories", "aapl:WearablesHomeandAccessoriesMember"), ("services", "us-gaap:ServiceMember")),
        _SALES, _SALES,
    ),
    "GOOG": RevenueMixLayout(
        FilingIdentity("0001652044", "0001652044-26-000018", "10-K", "goog-20251231.htm", "2026-02-05"),
        'xmlns:goog="http://www.google.com/20251231"', "us-gaap:StatementBusinessSegmentsAxis", "business_segments",
        ((2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")),
        (("google_services", "goog:GoogleServicesMember"), ("google_cloud", "goog:GoogleCloudMember"),
         ("other_bets", "us-gaap:AllOtherSegmentsMember")), _SALES, _REVENUE, frozenset({"hedging"}), hedging=True,
    ),
}


def extract_annual_revenue_mix(symbol, response, *, retrieved_at):
    layout = REVENUE_MIX_LAYOUTS.get(symbol)
    if (layout is None or not isinstance(response, FetchResponse) or response.final_url != layout.source_url
            or response.status != 200 or response.content_encoding != "identity" or not isinstance(response.body, bytes)
            or not 0 < len(response.body) <= MAX_DOCUMENT_BYTES
            or _stamp(retrieved_at) < _stamp(layout.filing.published_at, allow_date=True)):
        raise ValueError("A bounded copy of the selected original annual filing is required.")
    html = _decode_html(response.body, response.content_type)
    namespaces = html[:8192]
    if (any(namespace not in namespaces for namespace in (
            f'xmlns:xbrli="{INSTANCE}"', f'xmlns:xbrldi="{DIMENSIONS}"',
            'xmlns:ix="http://www.xbrl.org/2013/inlineXBRL"', 'xmlns:iso4217="http://www.xbrl.org/2003/iso4217"',
            layout.issuer_namespace))
            or not re.search(r'xmlns:us-gaap="https?://fasb\.org/us-gaap/\d{4}"', namespaces)
            or (layout.axis == _PRODUCTS and not re.search(r'xmlns:srt="https?://fasb\.org/srt/\d{4}"', namespaces))):
        raise ValueError("The original issuer taxonomy and currency could not be verified.")
    fields = {(layout.member_concept, member): name for name, member in layout.components}
    fields[layout.total_concept, None] = "total"
    if layout.hedging:
        fields[_HEDGING, None] = "hedging"
    expected = set(fields.values())
    amounts = monetary_facts(html, issuer=layout.filing.cik, currency="USD",
                             periods={(start, end) for _, start, end in layout.periods}, fields=fields,
                             outlays=expected-{"hedging"}, scales={"6"}, plain_fields=layout.plain,
                             dimension_axis=layout.axis)
    periods = []
    for year, start, end in layout.periods:
        observed = amounts.get((start, end), {})
        figures = {name: next(iter(values)) for name, values in observed.items() if len(values) == 1}
        if figures.keys() != expected or (total := figures.pop("total")) <= 0:
            continue
        if sum(figures.values(), Decimal(0)) != total:
            continue
        periods.append({"fiscal_year": year, "period_start": start, "period_end": end, "total": format(total, "f"),
                        "components": {name: format(value, "f") for name, value in figures.items()}})
    if not periods or periods[0]["period_end"] != layout.periods[0][2]:
        raise ValueError("The latest annual breakdown did not reconcile to consolidated revenue.")
    return {"kind": layout.kind, "source_url": layout.source_url, "accession": layout.filing.accession,
            "filed_at": layout.filing.published_at, "retrieved_at": retrieved_at, "unit": "USD", "periods": periods}
