"""Read reconciled annual and quarterly revenue breakdowns from bound SEC reports.

Design: docs/design/company-research.md
"""

from dataclasses import dataclass, replace
from datetime import date
from decimal import Decimal
from hashlib import sha256
import re

from .documents import FetchResponse, MAX_DOCUMENT_BYTES, _VisibleTextParser, _decode_html, _reject_block_page
from .earnings_headline import (
    _check_exhibit, _exhibit_html, analog_devices_revenue_layout, apple_earnings_product_service_profit,
    apple_earnings_revenue_categories, apple_earnings_revenue_regions,
)
from .inline_monetary_facts import DIMENSIONS, INSTANCE, monetary_facts
from .nvda_annual_cash_flow import NVDA_FY2026
from .source_documents import FilingIdentity, _stamp
from .tsm_quarter import _coordinates, _quarter_tables


_SALES = "us-gaap:RevenueFromContractWithCustomerExcludingAssessedTax"
_REVENUE = "us-gaap:Revenues"
_HEDGING = "us-gaap:RevenueNotFromContractWithCustomer"
_PRODUCTS = "srt:ProductOrServiceAxis"
_SEGMENTS = "us-gaap:StatementBusinessSegmentsAxis"

_AMAZON_CATEGORIES = (
    ("online_stores", "amzn:OnlineStoresMember"), ("physical_stores", "amzn:PhysicalStoresMember"),
    ("seller_services", "amzn:ThirdPartySellerServicesMember"), ("advertising_services", "us-gaap:AdvertisingMember"),
    ("subscription_services", "amzn:SubscriptionServicesMember"), ("aws", "amzn:AmazonWebServicesMember"),
    ("other_sales", "amzn:OtherServicesMember"),
)


@dataclass(frozen=True)
class RevenueMixLayout:
    """Where one issuer's inline-XBRL revenue breakdown lives and how to read it.

    `components` maps output names to dimension members on `axis`; `periods` lists
    (fiscal_year, start, end). Components must sum exactly to `total_concept`, and
    `scale` is the inline-XBRL scale attribute accepted ("6" = millions).
    """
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
    scale: str = "6"
    require_all_periods: bool = False
    required_dimension: tuple[str, str] | None = None

    @property
    def source_url(self):
        """SEC URL of the filing's primary document."""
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
        'xmlns:goog="http://www.google.com/20251231"', _SEGMENTS, "business_segments",
        ((2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")),
        (("google_services", "goog:GoogleServicesMember"), ("google_cloud", "goog:GoogleCloudMember"),
         ("other_bets", "us-gaap:AllOtherSegmentsMember")), _SALES, _REVENUE, frozenset({"hedging"}), hedging=True,
    ),
    "AMZN": RevenueMixLayout(
        FilingIdentity("0001018724", "0001018724-26-000004", "10-K", "amzn-20251231.htm", "2026-02-06"),
        'xmlns:amzn="http://www.amazon.com/20251231"', _PRODUCTS, "amazon_sales_categories",
        ((2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")),
        _AMAZON_CATEGORIES, _SALES, _SALES,
    ),
    "META": RevenueMixLayout(
        FilingIdentity("0001326801", "0001628280-26-003942", "10-K", "meta-20251231.htm", "2026-01-29"),
        'xmlns:meta="http://www.facebook.com/20251231"', _SEGMENTS, "meta_business_segments",
        ((2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")),
        (("family_of_apps", "meta:FamilyOfAppsMember"), ("reality_labs", "meta:RealityLabsMember")), _SALES, _SALES,
    ),
    "MSFT": RevenueMixLayout(
        FilingIdentity("0000789019", "0001193125-26-323660", "10-K", "msft-20260630.htm", "2026-07-29"),
        'xmlns:msft="http://www.microsoft.com/20260630"', _SEGMENTS, "microsoft_fy2026_segments",
        ((2026, "2025-07-01", "2026-06-30"), (2025, "2024-07-01", "2025-06-30"), (2024, "2023-07-01", "2024-06-30")),
        (("productivity_and_business_processes", "msft:ProductivityAndBusinessProcessesMember"),
         ("intelligent_cloud", "msft:IntelligentCloudMember"), ("more_personal_computing", "msft:MorePersonalComputingMember")),
        _SALES, _SALES,
    ),
    "LRCX": RevenueMixLayout(
        FilingIdentity("0000707549", "0000707549-26-000037", "10-K", "lrcx-20260628.htm", "2026-08-07"),
        'xmlns:lrcx="http://www.lamresearch.com/20260628"', _PRODUCTS, "lam_research_revenue",
        ((2026, "2025-06-30", "2026-06-28"), (2025, "2024-07-01", "2025-06-29"), (2024, "2023-06-26", "2024-06-30")),
        (("system_sales", "lrcx:SystemMember"), ("customer_support_and_other", "lrcx:CustomerSupportandOtherMember")),
        _SALES, _SALES, scale="3", require_all_periods=True,
    ),
    "ANET": RevenueMixLayout(
        FilingIdentity("0001596532", "0001596532-26-000013", "10-K", "anet-20251231.htm", "2026-02-17"),
        'xmlns:anet="http://www.arista.com/20251231"', _PRODUCTS, "arista_products_and_services",
        ((2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")),
        (("products", "us-gaap:ProductMember"), ("services", "us-gaap:ServiceMember")),
        _SALES, _SALES, plain=frozenset({"services"}), require_all_periods=True,
    ),
    "MRVL": RevenueMixLayout(
        FilingIdentity("0001835632", "0001835632-26-000011", "10-K", "mrvl-20260131.htm", "2026-03-11"),
        'xmlns:mrvl="http://www.marvell.com/20260131"', _PRODUCTS, "marvell_end_markets",
        ((2026, "2025-02-02", "2026-01-31"), (2025, "2024-02-04", "2025-02-01"), (2024, "2023-01-29", "2024-02-03")),
        (("data_center", "mrvl:DataCenterMember"), ("communications_and_other", "mrvl:CommunicationsAndOtherMember")),
        _SALES, _SALES, plain=frozenset({"communications_and_other"}), require_all_periods=True,
    ),
    "ARM": RevenueMixLayout(
        FilingIdentity("0001973239", "0001973239-26-000097", "20-F", "arm-20260331.htm", "2026-05-26"),
        'xmlns:arm="http://www.arm.com/20260331"', _PRODUCTS, "arm_revenue_sources",
        ((2026, "2025-04-01", "2026-03-31"), (2025, "2024-04-01", "2025-03-31"), (2024, "2023-04-01", "2024-03-31")),
        (("license_and_other", "arm:LicenseAndOtherRevenueMember"), ("royalties", "us-gaap:RoyaltyMember")),
        _SALES, _SALES, plain=frozenset({"license_and_other", "royalties"}), require_all_periods=True,
    ),
    "CLS": RevenueMixLayout(
        FilingIdentity("0001030894", "0001030894-26-000011", "10-K", "cls-20251231.htm", "2026-02-27"),
        'xmlns:cls="http://www.celestica.com/20251231"', _SEGMENTS, "celestica_segments",
        ((2025, "2025-01-01", "2025-12-31"), (2024, "2024-01-01", "2024-12-31"), (2023, "2023-01-01", "2023-12-31")),
        (("connectivity_and_cloud", "cls:CCSSegmentMember"), ("advanced_technology", "cls:ATSSegmentMember")),
        _SALES, _SALES, plain=frozenset({"advanced_technology"}), require_all_periods=True,
    ),
    "WDAY": RevenueMixLayout(
        FilingIdentity("0001327811", "0001327811-26-000014", "10-K", "wday-20260131.htm", "2026-03-06"),
        'xmlns:wday="http://www.workday.com/20260131"', _PRODUCTS, "workday_services",
        ((2026, "2025-02-01", "2026-01-31"), (2025, "2024-02-01", "2025-01-31"), (2024, "2023-02-01", "2024-01-31")),
        (("subscription_services", "wday:SubscriptionServicesMember"), ("professional_services", "wday:ProfessionalServicesMember")),
        _SALES, _SALES, plain=frozenset({"professional_services"}), require_all_periods=True,
    ),
    "ADSK": RevenueMixLayout(
        FilingIdentity("0000769397", "0000769397-26-000015", "10-K", "adsk-20260131.htm", "2026-03-03"),
        'xmlns:adsk="http://www.usa.autodesk.com/20260131"', _PRODUCTS, "autodesk_product_families",
        ((2026, "2025-02-01", "2026-01-31"), (2025, "2024-02-01", "2025-01-31"), (2024, "2023-02-01", "2024-01-31")),
        (("architecture_engineering_construction", "adsk:ArchitectureEngineeringConstructionAndOperationMember"),
         ("autocad", "adsk:AutoCADandAutoCADLTFamilyMember"), ("manufacturing", "adsk:ManufacturingMember"),
         ("media_and_entertainment", "adsk:MediaAndEntertainmentMember"), ("other_sales", "adsk:OtherMember")),
        _SALES, _SALES, plain=frozenset({"media_and_entertainment", "other_sales"}), require_all_periods=True,
    ),
}
EXPANDED_MIX_SYMBOLS = frozenset({"AMZN", "META", "MSFT"})

_APPLE_Q4_EXHIBIT = "a8-kex991q4202609262026.htm"
_APPLE_Q4_FILING = FilingIdentity("0000320193", "0000320193-26-000024", "8-K", "aapl-20261102.htm", "2026-11-02")
_APPLE_Q4_PERIODS = ((2026, "2026-06-28", "2026-09-26"), (2025, "2025-06-29", "2025-09-27"))
_NVIDIA_Q3_EXHIBIT = "q3fy27cfocommentary.htm"
_NVIDIA_Q3_FILING = FilingIdentity("0001045810", "0001045810-26-000088", "8-K", "nvda-20261117.htm", "2026-11-17")
_NVIDIA_Q3_PERIODS = ((2027, "2026-07-27", "2026-10-25"), (2026, "2025-07-28", "2025-10-26"))
_NVIDIA_PLATFORMS = (("data_center", "Data Center"), ("hyperscale", "Hyperscale"),
                     ("ai_clouds_industrial_enterprise", "AI Clouds, Industrial, & Enterprise"),
                     ("edge_computing", "Edge Computing"), ("total", "Total"))
_TSM_Q3_EXHIBIT = "a2026q3consolidatedreport-.htm"
_TSM_Q3_FILING = FilingIdentity("0001046179", "0001046179-26-000801", "6-K", "tsm-fsx20261113x6k.htm", "2026-11-13")
_TSM_Q3_PERIODS = ((2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30"))
_TSM_PLATFORM_CONTEXT = "the company categorized the net revenue mainly based on the countries where the customers are headquartered."
_ADI_Q4_FILING = FilingIdentity("0000006281", "0000006281-26-000087", "8-K", "adi-20261124.htm", "2026-11-24")
_ADI_Q4_EXHIBIT = "adiq426exhibit991.htm"
_ADI_MARKETS = (("industrial", "Industrial"), ("automotive", "Automotive"), ("communications", "Communications"), ("consumer", "Consumer"))
_ADI_Q4_PERIODS = ((2026, "2026-08-02", "2026-10-31"), (2025, "2025-08-03", "2025-11-01"))
_ADI_FULL_YEARS = ((2026, "2025-11-02", "2026-10-31"), (2025, "2024-11-03", "2025-11-01"))
_HPE_Q4_FILING = FilingIdentity("0001645590", "0001645590-26-000097", "8-K", "hpe-20261123.htm", "2026-11-23")
_HPE_Q4_EXHIBIT = "ex-991x11232026x8k.htm"
_HPE_Q4_PERIODS = ((2026, "2026-08-01", "2026-10-31"), (2025, "2025-08-01", "2025-10-31"))
_HPE_FULL_YEARS = ((2026, "2025-11-01", "2026-10-31"), (2025, "2024-11-01", "2025-10-31"))
_HPE_SEGMENTS = (("networking", "Networking"), ("cloud_and_ai", "Cloud & AI"),
                 ("corporate_investments_and_other", "Corporate Investments and Other"))
_HPE_ISSUER = "HEWLETT PACKARD ENTERPRISE COMPANY AND SUBSIDIARIES"
_HPE_DOLLARS_IN_MILLIONS = r"(?:[1-9][0-9]{0,2}(?:,[0-9]{3}){0,4}|0)"
_TSM_PLATFORMS = (("hpc", "high performance computing"), ("smartphone", "smartphone"), ("iot", "internet of things"),
                  ("automotive", "automotive"), ("consumer_electronics", "digital consumer electronics"), ("other_platforms", "others"))
_TSM_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,5})\Z", re.ASCII)
_ALPHABET_Q3 = replace(
    REVENUE_MIX_LAYOUTS["GOOG"],
    filing=FilingIdentity("0001652044", "0001652044-26-000084", "10-Q", "goog-20260930.htm", "2026-10-29"),
    issuer_namespace='xmlns:goog="http://www.google.com/20260930"',
    periods=((2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30")),
    plain=frozenset({"hedging", "other_bets"}),
)
_Q3_PERIODS = ((2026, "2026-07-01", "2026-09-30"), (2025, "2025-07-01", "2025-09-30"))
QUARTERLY_INLINE_MIX = {
    "GOOG": (3, _ALPHABET_Q3),
    "AMZN": (3, replace(
        REVENUE_MIX_LAYOUTS["AMZN"],
        filing=FilingIdentity("0001018724", "0001018724-26-000040", "10-Q", "amzn-20260930.htm", "2026-10-30"),
        issuer_namespace='xmlns:amzn="http://www.amazon.com/20260930"', periods=_Q3_PERIODS,
        components=tuple((name, "amzn:AdvertisingServicesMember" if name == "advertising_services" else member)
                         for name, member in _AMAZON_CATEGORIES),
    )),
    "META": (3, replace(
        REVENUE_MIX_LAYOUTS["META"],
        filing=FilingIdentity("0001326801", "0001628280-26-066773", "10-Q", "meta-20260930.htm", "2026-10-22"),
        issuer_namespace='xmlns:meta="http://www.facebook.com/20260930"', periods=_Q3_PERIODS,
        plain=frozenset({"reality_labs"}),
    )),
    "MSFT": (1, replace(
        REVENUE_MIX_LAYOUTS["MSFT"],
        filing=FilingIdentity("0000789019", "0001193125-26-436133", "10-Q", "msft-20260930.htm", "2026-10-28"),
        issuer_namespace='xmlns:msft="http://www.microsoft.com/20260930"', kind="microsoft_fy2027_segments",
        periods=((2027, "2026-07-01", "2026-09-30"), (2026, "2025-07-01", "2025-09-30")),
        components=(("agents_and_infra", "msft:AgentsAndInfraMember"), ("devices_and_consumer", "msft:DevicesAndConsumerMember")),
    )),
    "LRCX": (1, replace(
        REVENUE_MIX_LAYOUTS["LRCX"],
        filing=FilingIdentity("0000707549", "0000707549-26-000054", "10-Q", "lrcx-20260927.htm", "2026-10-22"),
        issuer_namespace='xmlns:lrcx="http://www.lamresearch.com/20260927"',
        periods=((2027, "2026-06-29", "2026-09-27"), (2026, "2025-06-30", "2025-09-28")),
    )),
    "ANET": (3, replace(
        REVENUE_MIX_LAYOUTS["ANET"],
        filing=FilingIdentity("0001596532", "0001596532-26-000254", "10-Q", "anet-20260930.htm", "2026-11-04"),
        issuer_namespace='xmlns:anet="http://www.arista.com/20260930"', periods=_Q3_PERIODS,
    )),
    "MRVL": (2, replace(
        REVENUE_MIX_LAYOUTS["MRVL"],
        filing=FilingIdentity("0001835632", "0001835632-26-000025", "10-Q", "mrvl-20260801.htm", "2026-08-28"),
        issuer_namespace='xmlns:mrvl="http://www.marvell.com/20260801"',
        periods=((2027, "2026-05-03", "2026-08-01"), (2026, "2025-05-04", "2025-08-02")),
    )),
    "ARM": (2, replace(
        REVENUE_MIX_LAYOUTS["ARM"],
        filing=FilingIdentity("0001973239", "0001973239-26-000142", "6-K", "arm-20260930.htm", "2026-11-04"),
        issuer_namespace='xmlns:arm="http://www.arm.com/20260930"',
        periods=((2027, "2026-07-01", "2026-09-30"), (2026, "2025-07-01", "2025-09-30")),
    )),
    "CLS": (3, replace(
        REVENUE_MIX_LAYOUTS["CLS"],
        filing=FilingIdentity("0001030894", "0001030894-26-000050", "10-Q", "cls-20260930.htm", "2026-10-26"),
        issuer_namespace='xmlns:cls="http://www.celestica.com/20260930"', periods=_Q3_PERIODS,
    )),
    "WDAY": (3, replace(
        REVENUE_MIX_LAYOUTS["WDAY"],
        filing=FilingIdentity("0001327811", "0001327811-26-000058", "10-Q", "wday-20261031.htm", "2026-11-24"),
        issuer_namespace='xmlns:wday="http://www.workday.com/20261031"',
        periods=((2027, "2026-08-01", "2026-10-31"), (2026, "2025-08-01", "2025-10-31")),
    )),
}
QUARTERLY_REVENUE_FILES = {
    "AAPL": (_APPLE_Q4_FILING, _APPLE_Q4_FILING.document_url(_APPLE_Q4_EXHIBIT)),
    "NVDA": (_NVIDIA_Q3_FILING, _NVIDIA_Q3_FILING.document_url(_NVIDIA_Q3_EXHIBIT)),
    "TSM": (_TSM_Q3_FILING, _TSM_Q3_FILING.document_url(_TSM_Q3_EXHIBIT)),
    **{symbol: (layout.filing, layout.source_url) for symbol, (_, layout) in QUARTERLY_INLINE_MIX.items()},
}


_MICROSOFT_PRODUCTS = replace(
    QUARTERLY_INLINE_MIX["MSFT"][1], axis=_PRODUCTS, kind="microsoft_product_offerings", require_all_periods=True,
    components=(("azure", "msft:AzureMember"), ("microsoft_365_cloud", "msft:MicrosoftThreeSixFiveCloudMember"),
                ("productivity_and_server_licensing", "msft:ProductivityAndServerLicensingMember"),
                ("search_and_advertising", "msft:SearchAndAdvertisingMember"), ("xbox", "msft:XBOXMember"),
                ("industry_solutions", "msft:IndustrySolutionsMember"),
                ("windows_oem_and_devices", "msft:WindowsOEMAndDevicesMember"),
                ("frontier_and_support_services", "msft:FrontierAndSupportServicesMember")),
)

_APPLE_GEOGRAPHY = replace(
    REVENUE_MIX_LAYOUTS["AAPL"], axis=_SEGMENTS, kind="apple_geographic_segments", require_all_periods=True,
    required_dimension=("srt:ConsolidationItemsAxis", "us-gaap:OperatingSegmentsMember"),
    components=(("americas", "aapl:AmericasSegmentMember"), ("europe", "aapl:EuropeSegmentMember"),
                ("greater_china", "aapl:GreaterChinaSegmentMember"), ("japan", "aapl:JapanSegmentMember"),
                ("rest_of_asia_pacific", "aapl:RestOfAsiaPacificSegmentMember")),
)


def extract_microsoft_product_revenue(response, *, retrieved_at):
    """Read the two like-for-like product columns in Microsoft's fiscal Q1 2027 filing."""
    return _inline_revenue_mix(_MICROSOFT_PRODUCTS, response, retrieved_at, quarter=QUARTERLY_INLINE_MIX["MSFT"][0])


def extract_apple_geographic_revenue(response, *, retrieved_at, quarterly=False):
    """Read the same five reported geographic segments from the 10-K or earnings exhibit."""
    if not quarterly:
        return _inline_revenue_mix(_APPLE_GEOGRAPHY, response, retrieved_at)
    filing, source = QUARTERLY_REVENUE_FILES["AAPL"]
    _check_response(response, filing, source, retrieved_at)
    dates, amounts = apple_earnings_revenue_regions(response, filename=_APPLE_Q4_EXHIBIT, sequence=2)
    if dates != tuple(end for _, _, end in _APPLE_Q4_PERIODS):
        raise ValueError("Apple's reported quarters do not match the selected fiscal periods.")
    periods = [_period(*interval, total, figures) for interval, (total, figures) in zip(_APPLE_Q4_PERIODS, amounts)]
    report = _report(_APPLE_GEOGRAPHY.kind, filing, source, retrieved_at, periods, quarter=4)
    report["source_sha256"] = sha256(response.body).hexdigest()
    return report


_APPLE_COST = "us-gaap:CostOfGoodsAndServicesSold"
_APPLE_PROFIT_FIELDS = {
    (_SALES, "us-gaap:ProductMember"): "products_sales",
    (_SALES, "us-gaap:ServiceMember"): "services_sales",
    (_APPLE_COST, "us-gaap:ProductMember"): "products_cost",
    (_APPLE_COST, "us-gaap:ServiceMember"): "services_cost",
    (_SALES, None): "sales", (_APPLE_COST, None): "cost", ("us-gaap:GrossProfit", None): "gross_profit",
}


def extract_apple_product_service_profit(response, *, retrieved_at, quarterly=False):
    """Return Apple's products/services sales, cost and gross profit per period.

    Reads the 10-K inline facts, or the Q4 earnings exhibit when `quarterly`. Raises
    ValueError unless each column reconciles to the consolidated statement and to
    the geographic total from `extract_apple_geographic_revenue`.
    """
    report = extract_apple_geographic_revenue(response, retrieved_at=retrieved_at, quarterly=quarterly)
    if quarterly:
        dates, columns = apple_earnings_product_service_profit(response, filename=_APPLE_Q4_EXHIBIT, sequence=2)
        if dates != tuple(end for _, _, end in _APPLE_Q4_PERIODS):
            raise ValueError("Apple's profitability columns do not match the selected quarters.")
        periods = _APPLE_Q4_PERIODS
    else:
        periods = REVENUE_MIX_LAYOUTS["AAPL"].periods
        observed = monetary_facts(_decode_html(response.body, response.content_type), issuer="0000320193",
                                 currency="USD", periods={(start, end) for _, start, end in periods},
                                 fields=_APPLE_PROFIT_FIELDS, outlays=set(_APPLE_PROFIT_FIELDS.values()), scales={"6"},
                                 dimension_axis=_PRODUCTS)
        columns = tuple({field: next(iter(values)) for field, values in observed.get((start, end), {}).items()
                         if len(values) == 1} for _, start, end in periods)
    rows = []
    for (_, _, end), column, geographic in zip(periods, columns[:len(periods)], report["periods"], strict=True):
        if (column.keys() != set(_APPLE_PROFIT_FIELDS.values())
                or column["products_sales"] + column["services_sales"] != column["sales"]
                or column["products_cost"] + column["services_cost"] != column["cost"]
                or column["sales"] - column["cost"] != column["gross_profit"]
                or column["sales"] != Decimal(geographic["total"])
                or not 0 <= column["products_cost"] <= column["products_sales"]
                or not 0 <= column["services_cost"] <= column["services_sales"]):
            raise ValueError("Apple's product and service profit does not reconcile to its consolidated statement.")
        rows.append({"period_end": end, **{field: format(value, "f") for field, value in column.items()}})
    return {"source_sha256": report["source_sha256"], "periods": rows}


def extract_annual_revenue_mix(symbol, response, *, retrieved_at):
    """Return the annual revenue breakdown for a symbol in `REVENUE_MIX_LAYOUTS`; ValueError otherwise."""
    layout = REVENUE_MIX_LAYOUTS.get(symbol)
    if layout is None:
        raise ValueError("The original annual filing is not supported.")
    return _inline_revenue_mix(layout, response, retrieved_at)


def extract_quarterly_revenue_mix(symbol, response, *, retrieved_at):
    """Return the latest-quarter revenue breakdown for a supported symbol.

    Inline-XBRL 10-Q layouts come from `QUARTERLY_INLINE_MIX`; NVDA, TSM (in TWD)
    and AAPL are parsed from their earnings exhibits. Raises ValueError for any
    other symbol or a response that is not the bound original filing.
    """
    if symbol in QUARTERLY_INLINE_MIX:
        quarter, layout = QUARTERLY_INLINE_MIX[symbol]
        return _inline_revenue_mix(layout, response, retrieved_at, quarter=quarter)
    if symbol not in QUARTERLY_REVENUE_FILES:
        raise ValueError("The original quarterly filing is not supported.")
    filing, source = QUARTERLY_REVENUE_FILES[symbol]
    _check_response(response, filing, source, retrieved_at)
    if symbol == "NVDA":
        periods = _nvidia_market_platforms(response)
        return _report("market_platforms", filing, source, retrieved_at, periods, quarter=3)
    if symbol == "TSM":
        periods = _tsm_sales_platforms(response)
        return _report("sales_platforms", filing, source, retrieved_at, periods, quarter=3, unit="TWD")
    dates, amounts = apple_earnings_revenue_categories(response, filename=_APPLE_Q4_EXHIBIT, sequence=2)
    if dates != tuple(end for _, _, end in _APPLE_Q4_PERIODS):
        raise ValueError("Apple's reported quarters do not match the selected fiscal periods.")
    periods = [_period(*interval, total, figures) for interval, (total, figures) in zip(_APPLE_Q4_PERIODS, amounts)]
    return _report("products_and_services", filing, source, retrieved_at, periods, quarter=4)


def extract_analog_devices_revenue_mix(bound, response, *, retrieved_at):
    """Return ADI's end-market revenue as {"quarterly": report, "annual": report}.

    Parses the printed "Revenue trends by end market" table in the fiscal 2026 Q4
    exhibit (amounts in thousands) and checks every share and Y/Y figure against
    the reported amounts to within half a percentage point.
    """
    source = _ADI_Q4_FILING.document_url(_ADI_Q4_EXHIBIT)
    if bound.filing != _ADI_Q4_FILING or bound.source_url != source or bound.selection.sequence != 2:
        raise ValueError("Analog Devices' original fiscal 2026 exhibit is required.")
    visible, ends, revenue = analog_devices_revenue_layout(bound, response, retrieved_at=retrieved_at)
    if ends != tuple(end for _, _, end in _ADI_Q4_PERIODS):
        raise ValueError("Analog Devices' consolidated results did not establish the selected fiscal quarter.")
    lines = [" ".join(line.split()) for line in visible.splitlines() if line.strip()]
    heading = "REVENUE TRENDS BY END MARKET"
    footer = "*The sum of the individual percentages may not equal the total due to rounding."
    if lines.count(heading) != 1 or lines.count(footer) != 1:
        raise ValueError("The original filing must contain a unique end-market disclosure.")
    start, finish = lines.index(heading), lines.index(footer)
    if (start == 0 or lines[start - 1] != "ANALOG DEVICES, INC." or not 20 <= finish - start <= 35
            or lines[start + 1:start + 3] != ["(Unaudited)", "(In thousands)"]):
        raise ValueError("The end-market disclosure must name Analog Devices and its reported units.")
    section = " ".join(lines[start + 3:finish])
    intro, separate, tables = section.partition("Three Months Ended ")
    quarter_rows, annual_label, annual_rows = tables.partition("Twelve Months Ended ")
    if not intro.startswith("The categorization of revenue by end market ") or not separate or not annual_label:
        raise ValueError("The end-market disclosure must separate quarter and annual amounts.")
    reports = {}
    for name, table, intervals, totals, fiscal_quarter in (("quarterly", quarter_rows, _ADI_Q4_PERIODS, revenue[:2], 4),
                                                           ("annual", annual_rows, _ADI_FULL_YEARS, revenue[2:], None)):
        periods = _analog_devices_market_periods(table.strip(), intervals, totals)
        report = _report("analog_devices_end_markets", _ADI_Q4_FILING, source, retrieved_at, periods, quarter=fiscal_quarter)
        reports[name] = {**report, "source_sha256": sha256(response.body).hexdigest()}
    return reports


def _analog_devices_market_periods(table, intervals, consolidated):
    header = "Oct. 31, 2026 Nov. 1, 2025 Revenue % of revenue* Y/Y % Revenue % of revenue* "
    if not table.startswith(header):
        raise ValueError("The end-market dates or comparison columns could not be verified.")
    remaining = table.removeprefix(header)
    amount = r"([1-9][0-9]{0,2}(?:,[0-9]{3}){0,3}|0)"
    parts = {}
    for field, label in (*_ADI_MARKETS, ("total", "Total revenue")):
        dollar = r"\$ " if field in {"industrial", "total"} else ""
        row = re.match(re.escape(label) + " " + dollar + amount + r" ([0-9]{1,3})% (-?[0-9]{1,3})% "
                       + dollar + amount + r" ([0-9]{1,3})%(?: |$)", remaining, flags=re.ASCII)
        if row is None:
            raise ValueError("An end-market row is missing or does not occupy the printed columns.")
        current, prior = (Decimal(row[i].replace(",", "")) for i in (1, 4))
        if (prior <= 0 or abs(current / consolidated[0] * 100 - int(row[2])) > Decimal("0.5")
                or abs(prior / consolidated[1] * 100 - int(row[5])) > Decimal("0.5")
                or abs((current - prior) / prior * 100 - int(row[3])) > Decimal("0.5")):
            raise ValueError("The published end-market shares or growth do not reconcile to their reported amounts.")
        parts[field] = (current, prior)
        remaining = remaining[row.end():]
    total = parts.pop("total")
    if remaining or total != consolidated or tuple(map(sum, zip(*parts.values()))) != total:
        raise ValueError("End-market amounts must sum to the independently reported consolidated totals.")
    return [_period(*interval, total[column] * 1_000, {field: values[column] * 1_000 for field, values in parts.items()})
            for column, interval in enumerate(intervals)]


def extract_hpe_revenue_mix(bound, response, *, retrieved_at):
    """Return HPE's segment net revenue as {"quarterly": report, "annual": report}.

    Parses the printed segment and earnings tables in the fiscal 2026 Q4 exhibit
    (in millions); segments must sum to total segment and consolidated net revenue.
    """
    source = _HPE_Q4_FILING.document_url(_HPE_Q4_EXHIBIT)
    if bound.filing != _HPE_Q4_FILING or bound.source_url != source or bound.selection.sequence != 2:
        raise ValueError("HPE’s original fourth-quarter exhibit is required.")
    html = _check_exhibit(bound, response, retrieved_at)
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    visible = parser.visible_text()
    _reject_block_page(html, visible)
    rows = [" ".join(line.split()) for line in visible.splitlines() if line.strip()]
    reports = {}
    for name, heading, printed_dates, intervals, columns, fiscal_quarter in (
        ("quarterly", "For the three months ended", "October 31, 2026 July 31, 2026 October 31, 2025",
         _HPE_Q4_PERIODS, (0, 2), 4),
        ("annual", "Year Ended", "October 31, 2026 October 31, 2025", _HPE_FULL_YEARS, (0, 1), None),
    ):
        dates = ("(Unaudited)", heading, printed_dates)
        breakdown = _hpe_mix_rows(rows, (_HPE_ISSUER, "Segment Information", *dates, "In millions", "Net Revenue(5):"), 6)
        statement = _hpe_mix_rows(rows, (_HPE_ISSUER, "Condensed Consolidated Statements of Earnings", *dates,
                                        "In millions, except per share amounts"), 2)
        net_revenue, costs = statement
        if costs != "Costs and Expenses:" or breakdown[0] != "Networking" or breakdown[-1] != "Earnings Before Taxes(5):":
            raise ValueError("HPE’s net revenue or segment table is missing its printed boundaries.")
        count = columns[-1] + 1
        consolidated = _hpe_mix_amounts(net_revenue, "Net revenue ", count, dollar=True)
        total = _hpe_mix_amounts(breakdown[-2], "Total segment net revenue ", count)
        parts = {field: _hpe_mix_amounts(line, "" if index == 0 else label + " ", count, dollar=index == 0)
                 for index, ((field, label), line) in enumerate(zip(_HPE_SEGMENTS, breakdown[1:4]))}
        if total != consolidated or tuple(map(sum, zip(*parts.values()))) != total:
            raise ValueError("HPE’s reported segments did not reconcile to consolidated net revenue.")
        periods = [_period(*interval, total[column] * 1_000_000,
                           {field: amounts[column] * 1_000_000 for field, amounts in parts.items()})
                   for interval, column in zip(intervals, columns)]
        report = _report("hpe_segments", _HPE_Q4_FILING, source, retrieved_at, periods, quarter=fiscal_quarter)
        reports[name] = {**report, "source_sha256": sha256(response.body).hexdigest()}
    return reports


def _hpe_mix_rows(rows, heading, count):
    starts = [index + len(heading) for index in range(len(rows)) if tuple(rows[index:index + len(heading)]) == heading]
    if len(starts) != 1 or len(rows) < starts[0] + count:
        raise ValueError("HPE’s issuer, period and printed table heading must match exactly once.")
    return rows[starts[0]:starts[0] + count]


def _hpe_mix_amounts(row, label, count, *, dollar=False):
    amount = (r"\$ " if dollar else "") + f"({_HPE_DOLLARS_IN_MILLIONS})"
    match = re.fullmatch(re.escape(label) + " ".join([amount] * count), row)
    if match is None:
        raise ValueError("HPE’s reported dollar amounts must occupy the expected columns.")
    return tuple(Decimal(value.replace(",", "")) for value in match.groups())


def _tsm_sales_platforms(response):
    html = _exhibit_html(response, 2, _TSM_Q3_EXHIBIT)
    consolidated, tables = _quarter_tables(html, date(2026, 9, 30), disclosure_heading=_TSM_PLATFORM_CONTEXT)
    matches = [rows for context, rows in tables if context.endswith(_TSM_PLATFORM_CONTEXT)]
    if len(matches) != 1:
        raise ValueError("The original TSMC filing must have one Platform table.")
    rows = [row for row in matches[0] if any(cell.text for cell in row)]
    if len(rows) != len(_TSM_PLATFORMS) + 3 or any(sum(cell.span for cell in row) != 8 for row in rows):
        raise ValueError("The TSMC Platform table must have the published columns and line items.")
    groups, years, *figures, total_row = [list(_coordinates(row)) for row in rows]
    # Amounts occupy grid columns 1-2, 3-4, 5-6, 7-8: Q3 2026, Q3 2025, nine months 2026, nine months 2025.
    amounts = [(column, column + 1) for column in (1, 3, 5, 7)]
    if (groups != [(1, 4, "three months ended september 30"), (5, 8, "nine months ended september 30")]
            or years != [(0, 1, "platform"), *[(left, right, str(year)) for (left, right), year in zip(amounts, (2026, 2025, 2026, 2025))]]):
        raise ValueError("The TSMC Platform table did not establish the third-quarter year pair.")

    def read(row, *, dollars):
        if [(left, right) for left, right, _ in row] != amounts:
            raise ValueError("Amounts must bind to their published quarter and cumulative columns.")
        values = []
        for _, _, text in row:
            value = text.removeprefix("$") if dollars and text.startswith("$") else text
            if text.startswith("$") != dollars or not _TSM_AMOUNT.fullmatch(value):
                raise ValueError("A TSMC Platform amount has an unexpected format.")
            values.append(Decimal(value.replace(",", "")))
        return tuple(values)

    parts = {}
    for index, ((field, label), row) in enumerate(zip(_TSM_PLATFORMS, figures)):
        if not row or row[0] != (0, 1, label):
            raise ValueError("A TSMC Platform line item is missing or out of order.")
        parts[field] = read(row[1:], dollars=index == 0)
    total = read(total_row, dollars=True)
    if total[:2] != consolidated or any(sum(column) != value for column, value in zip(zip(*parts.values()), total)):
        raise ValueError("TSMC's Platform lines must sum to the independently reported consolidated revenue.")
    return [_period(*period, total[index] * 1000, {field: values[index] * 1000 for field, values in parts.items()})
            for index, period in enumerate(_TSM_Q3_PERIODS)]


def _nvidia_market_platforms(response):
    html = _exhibit_html(response, 3, _NVIDIA_Q3_EXHIBIT, document_type="EX-99.2")
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    visible = parser.visible_text()
    _reject_block_page(html, visible)
    lines = [line for line in visible.splitlines() if line.strip()]
    heading = "Revenue by Market Platform"
    if lines[:2] != ["CFO Commentary on Third Quarter Fiscal 2027 Results", "Q3 Fiscal 2027 Summary"] or lines.count(heading) != 1:
        raise ValueError("A unique NVIDIA fiscal-quarter platform breakdown is required.")
    index = lines.index(heading)
    header, *rows = lines[index+1:index+8]
    if (header != "($ in billions)\tQ3 FY27\tQ2 FY27\tQ3 FY26\tQ/Q*\tY/Y*"
            or len(rows) != 6 or rows[-1] != "*Q/Q and Y/Y calculated based on $ in millions"):
        raise ValueError("NVIDIA's period, unit or growth headers could not be verified.")
    amounts, growth = {}, {}
    for (field, label), row in zip(_NVIDIA_PLATFORMS, rows[:-1]):
        cells = row.split("\t")
        dollar = r"\$" if field in {"total", "data_center"} else ""
        if (len(cells) != 8 or cells[0] != label or cells[5::2] != ["%", "%"]
                or any(not re.fullmatch(dollar + r"[0-9]{1,3}\.[0-9]", cell) for cell in cells[1:4])
                or any(not re.fullmatch(r"(?:0|[1-9][0-9]{0,2})", cell) for cell in cells[4::2])):
            raise ValueError("The NVIDIA platform values do not match their reported columns.")
        amounts[field] = tuple(Decimal(cell.lstrip("$")).scaleb(9) for cell in cells[1:4])
        if field != "total":
            growth[field] = cells[6]
    for data_center, hyperscale, acie, edge, total in zip(*amounts.values()):
        if hyperscale + acie != data_center or data_center + edge != total or total <= 0:
            raise ValueError("NVIDIA's platform revenues do not reconcile at the reported precision.")
    total = amounts.pop("total")
    periods = [_period(*period, total[column], {name: series[column] for name, series in amounts.items()})
               for period, column in zip(_NVIDIA_Q3_PERIODS, (0, 2))]
    periods[0]["reported_growth_percent"] = growth
    return periods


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
            or ((layout.axis == _PRODUCTS or layout.required_dimension)
                and not re.search(r'xmlns:srt="https?://fasb\.org/srt/\d{4}"', namespaces))):
        raise ValueError("The original issuer taxonomy and currency could not be verified.")
    fields = {(layout.member_concept, member): name for name, member in layout.components}
    fields[layout.total_concept, None] = "total"
    if layout.hedging:
        fields[_HEDGING, None] = "hedging"
    expected = set(fields.values())
    amounts = monetary_facts(html, issuer=layout.filing.cik, currency="USD",
                             periods={(start, end) for _, start, end in layout.periods}, fields=fields,
                             outlays=expected-{"hedging"}, scales={layout.scale}, plain_fields=layout.plain,
                             dimension_axis=layout.axis, required_dimension=layout.required_dimension)
    periods = []
    for year, start, end in layout.periods:
        observed = amounts.get((start, end), {})
        figures = {name: next(iter(values)) for name, values in observed.items() if len(values) == 1}
        if figures.keys() != expected or (total := figures.pop("total")) <= 0:
            continue
        if sum(figures.values(), Decimal(0)) != total:
            continue
        periods.append(_period(year, start, end, total, figures))
    if (not periods or periods[0]["period_end"] != layout.periods[0][2]
            or (layout.require_all_periods and len(periods) != len(layout.periods))):
        raise ValueError("The latest breakdown did not reconcile to consolidated revenue.")
    report = _report(layout.kind, layout.filing, layout.source_url, retrieved_at, periods, quarter=quarter)
    if layout.require_all_periods:
        report["source_sha256"] = sha256(response.body).hexdigest()
    return report


def _period(year, start, end, total, figures):
    return {"fiscal_year": year, "period_start": start, "period_end": end, "total": format(total, "f"),
            "components": {name: format(value, "f") for name, value in figures.items()}}


def _report(kind, filing, source, retrieved_at, periods, *, quarter=None, unit="USD"):
    return {"kind": kind, "source_url": source, "accession": filing.accession,
            "filed_at": filing.published_at, "retrieved_at": retrieved_at, "unit": unit, "periods": periods,
            **({"fiscal_quarter": quarter} if quarter is not None else {})}
