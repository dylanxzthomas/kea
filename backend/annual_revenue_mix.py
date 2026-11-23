"""Read reconciled annual and quarterly revenue breakdowns from bound SEC reports."""

from dataclasses import dataclass, replace
from decimal import Decimal
import re

from .documents import FetchResponse, MAX_DOCUMENT_BYTES, _decode_html
from .earnings_headline import apple_earnings_revenue_categories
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

_APPLE_Q4_EXHIBIT = "a8-kex991q4202609262026.htm"
_APPLE_Q4_FILING = FilingIdentity("0000320193", "0000320193-26-000024", "8-K", "aapl-20261102.htm", "2026-11-02")
_APPLE_Q4_PERIODS = ((2026, "2026-06-28", "2026-09-26"), (2025, "2025-06-29", "2025-09-27"))
_ALPHABET_Q3 = replace(
    REVENUE_MIX_LAYOUTS["GOOG"],
    filing=FilingIdentity("0001652044", "0001652044-26-000084", "10-Q", "goog-20260930.htm", "2026-10-29"),
    issuer_namespace='xmlns:goog="http://www.google.com/20260930"',
    periods=((2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")),
    plain=frozenset({"hedging", "other_bets"}),
)
QUARTERLY_REVENUE_FILES = {
    "AAPL": (_APPLE_Q4_FILING, _APPLE_Q4_FILING.document_url(_APPLE_Q4_EXHIBIT)),
    "GOOG": (_ALPHABET_Q3.filing, _ALPHABET_Q3.source_url),
}


def extract_annual_revenue_mix(symbol, response, *, retrieved_at):
    layout = REVENUE_MIX_LAYOUTS.get(symbol)
    if layout is None:
        raise ValueError("The original annual filing is not supported.")
    return _inline_revenue_mix(layout, response, retrieved_at)


def extract_quarterly_revenue_mix(symbol, response, *, retrieved_at):
    if symbol == "GOOG":
        return _inline_revenue_mix(_ALPHABET_Q3, response, retrieved_at, quarter=3)
    if symbol != "AAPL":
        raise ValueError("The original quarterly filing is not supported.")
    filing, source = QUARTERLY_REVENUE_FILES[symbol]
    _check_response(response, filing, source, retrieved_at)
    dates, amounts = apple_earnings_revenue_categories(response, filename=_APPLE_Q4_EXHIBIT, sequence=2)
    if dates != tuple(end for _, _, end in _APPLE_Q4_PERIODS):
        raise ValueError("Apple's reported quarters do not match the selected fiscal periods.")
    periods = [_period(*interval, total, figures) for interval, (total, figures) in zip(_APPLE_Q4_PERIODS, amounts)]
    return _report("products_and_services", filing, source, retrieved_at, periods, quarter=4)


def _check_response(response, filing, source, retrieved_at):
    if (not isinstance(response, FetchResponse) or response.final_url != source
            or response.status != 200 or response.content_encoding != "identity" or not isinstance(response.body, bytes)
            or not 0 < len(response.body) <= MAX_DOCUMENT_BYTES
            or _stamp(retrieved_at) < _stamp(filing.published_at, allow_date=True)):
        raise ValueError("A bounded copy of the selected original filing is required.")


def _inline_revenue_mix(layout, response, retrieved_at, *, quarter=None):
    _check_response(response, layout.filing, layout.source_url, retrieved_at)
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
        periods.append(_period(year, start, end, total, figures))
    if not periods or periods[0]["period_end"] != layout.periods[0][2]:
        raise ValueError("The latest breakdown did not reconcile to consolidated revenue.")
    return _report(layout.kind, layout.filing, layout.source_url, retrieved_at, periods, quarter=quarter)


def _period(year, start, end, total, figures):
    return {"fiscal_year": year, "period_start": start, "period_end": end, "total": format(total, "f"),
            "components": {name: format(value, "f") for name, value in figures.items()}}


def _report(kind, filing, source, retrieved_at, periods, *, quarter=None):
    return {"kind": kind, "source_url": source, "accession": filing.accession,
            "filed_at": filing.published_at, "retrieved_at": retrieved_at, "unit": "USD", "periods": periods,
            **({"fiscal_quarter": quarter} if quarter is not None else {})}
