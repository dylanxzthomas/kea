"""Extract directly reported quarterly figures from supported SEC earnings exhibits.

Design: docs/design/company-research.md
"""
from dataclasses import dataclass, replace
from datetime import date
from decimal import Decimal
from hashlib import sha256
import re

from .documents import FetchResponse, _VisibleTextParser, _decode_html, _reject_block_page
from .source_documents import IndexedDocument, _stamp


_APPLE = "0000320193"
_ALPHABET = "0001652044"
_NVIDIA = "0001045810"
_AMD = "0000002488"
_BROADCOM = "0001730168"
_CROWDSTRIKE = "0001535527"
_ZSCALER = "0001713683"
_ANALOG_DEVICES = "0000006281"
_HPE = "0001645590"
_DELL = "0001571996"
_LAM_RESEARCH = "0000707549"
_APPLIED_MATERIALS = "0000006951"
_ASTERA_LABS = "0001736297"
_ARISTA = "0001596532"
_CELESTICA = "0001030894"
_AUTODESK = "0000769397"
_WORKDAY = "0001327811"
_MICROSOFT = "0000789019"
_PALANTIR = "0001321655"
_ROCKET_LAB = "0001819994"
PEER_EARNINGS_SYMBOLS = ("AMD", "AVGO")
EARNINGS_ARCHIVE_SYMBOLS = ("AAPL", "GOOG", "NVDA", "MSFT", *PEER_EARNINGS_SYMBOLS)
LISTED_EARNINGS_ISSUERS = {
    "ADI": (_ANALOG_DEVICES, "Nasdaq"), "ADSK": (_AUTODESK, "Nasdaq"), "ALAB": (_ASTERA_LABS, "Nasdaq"),
    "AMAT": (_APPLIED_MATERIALS, "Nasdaq"), "ANET": (_ARISTA, "NYSE"),
    "CLS": (_CELESTICA, "NYSE"), "CRWD": (_CROWDSTRIKE, "Nasdaq"),
    "DELL": (_DELL, "NYSE"), "HPE": (_HPE, "NYSE"), "LRCX": (_LAM_RESEARCH, "Nasdaq"),
    "PLTR": (_PALANTIR, "Nasdaq"), "RKLB": (_ROCKET_LAB, "Nasdaq"), "WDAY": (_WORKDAY, "Nasdaq"), "ZS": (_ZSCALER, "Nasdaq"),
}
_HPE_COMPANY = "HEWLETT PACKARD ENTERPRISE COMPANY AND SUBSIDIARIES"
_HPE_HEADING = "Condensed Consolidated Statements of Earnings"
_HPE_QUARTER = "For the three months ended"
_HPE_UNITS = "In millions, except per share amounts"
_DELL_COMPANY = "DELL TECHNOLOGIES INC."
_DELL_HEADING = "Condensed Consolidated Statements of Income and Related Financial Highlights"
_DELL_UNITS = "(in millions, except per share amounts and percentages; unaudited)"
_DELL_PERIOD = "Three Months Ended"
_LAM_COMPANY = "LAM RESEARCH CORPORATION"
_LAM_HEADING = "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS"
_LAM_UNITS = "(in thousands, except per share data and percentages)"
_LAM_PERIOD = "Three Months Ended"
_APPLIED_COMPANY = "APPLIED MATERIALS, INC."
_APPLIED_HEADING = "UNAUDITED CONSOLIDATED CONDENSED STATEMENTS OF OPERATIONS"
_APPLIED_UNITS = "(In millions, except per share amounts)"
_ASTERA_COMPANY = "ASTERA LABS, INC."
_ASTERA_HEADING = "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS (Unaudited)"
_ASTERA_UNITS = "(In thousands, except per share amounts)"
_ARISTA_COMPANY = "ARISTA NETWORKS, INC."
_ARISTA_UNITS = "(Unaudited, in millions, except per share amounts)"
_CELESTICA_COMPANY = "CELESTICA INC."
_CELESTICA_HEADING = "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS"
_CELESTICA_UNITS = "(in millions of U.S. dollars, except per share amounts)"
_AUTODESK_UNITS = "(In millions, except per share data)"
_WORKDAY_UNITS = "(in millions, except number of shares which are reflected in thousands and per share data)"
_MICROSOFT_UNITS = "(In millions, except per share amounts) (Unaudited)"
_PALANTIR_UNITS = "(in thousands, except per share amounts)"
_ROCKET_LAB_COMPANY = "ROCKET LAB CORPORATION AND SUBSIDIARIES"
_ROCKET_LAB_STATEMENT = "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS"
_ROCKET_LAB_UNITS = "(unaudited; in thousands, except share and per share data)"
_SOFTWARE_STATEMENT = "Condensed Consolidated Statements of Operations"
_SOFTWARE_UNITS = {_AUTODESK: _AUTODESK_UNITS, _WORKDAY: _WORKDAY_UNITS}
_STATEMENTS = {
    _APPLE: ("Apple Inc.", "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS (Unaudited)", "Total net sales (1)"),
    _ALPHABET: ("Alphabet Inc.", "CONSOLIDATED STATEMENTS OF INCOME", "Revenues"),
    _NVIDIA: ("NVIDIA CORPORATION", "CONDENSED CONSOLIDATED STATEMENTS OF INCOME", "Revenue"),
    _AMD: ("ADVANCED MICRO DEVICES, INC.", "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS", "Net revenue"),
    _BROADCOM: ("BROADCOM INC.", "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS — UNAUDITED", "Net revenue"),
    _CROWDSTRIKE: ("CROWDSTRIKE HOLDINGS, INC.", "Condensed Consolidated Statements of Operations", "Total revenue"),
    _ZSCALER: ("ZSCALER, INC.", "Condensed Consolidated Statements of Operations", "Revenue"),
    _ANALOG_DEVICES: ("ANALOG DEVICES, INC.", "CONSOLIDATED STATEMENTS OF INCOME", "Revenue"),
    _HPE: (_HPE_COMPANY, _HPE_HEADING, "Net revenue"),
    _DELL: (_DELL_COMPANY, _DELL_HEADING, "Total net revenue"),
    _LAM_RESEARCH: (_LAM_COMPANY, _LAM_HEADING, "Revenue"),
    _APPLIED_MATERIALS: (_APPLIED_COMPANY, _APPLIED_HEADING, "Revenue"),
    _ASTERA_LABS: (_ASTERA_COMPANY, _ASTERA_HEADING, "Revenue"),
    _ARISTA: (_ARISTA_COMPANY, "Condensed Consolidated Income Statements", "Total revenue"),
    _CELESTICA: (_CELESTICA_COMPANY, _CELESTICA_HEADING, "Revenue"),
    _AUTODESK: ("Autodesk, Inc.", _SOFTWARE_STATEMENT, "Total net revenue"),
    _WORKDAY: ("Workday, Inc.", _SOFTWARE_STATEMENT, "Total revenues"),
    _MICROSOFT: ("MICROSOFT CORPORATION", "INCOME STATEMENTS", "Total revenue"),
    _PALANTIR: ("Palantir Technologies Inc.", _SOFTWARE_STATEMENT, "Revenue"),
    _ROCKET_LAB: (_ROCKET_LAB_COMPANY, _ROCKET_LAB_STATEMENT, "Total revenues"),
}
_MAX_EXHIBIT_BYTES = 2_000_000
# Statement tables are bound by colspan geometry: (start, end) column spans for each period's
# amount, the "three months" header group and the "full year / nine months" totals group.
_TABLE_WIDTH = 24
_PERIOD_COLUMNS = ((3, 6), (9, 12), (15, 18), (21, 24))
_QUARTER_GROUP = (3, 12)
_TOTALS_GROUP = (15, 24)
_NVIDIA_TABLE_WIDTH = 30
_NVIDIA_PERIOD_COLUMNS = ((9, 12), (15, 18), (21, 24), (27, 30))
_NVIDIA_QUARTER_GROUP = (9, 18)
_NVIDIA_TOTALS_GROUP = (21, 30)
_PEER_TABLE_WIDTH = 33
_PEER_PERIOD_COLUMNS = ((6, 9), (12, 15), (18, 21), (24, 27), (30, 33))
_TABLE_TAGS = {"table", "thead", "tbody", "tfoot", "tr", "td", "th"}
_MONTHS = ("January", "February", "March", "April", "May", "June",
           "July", "August", "September", "October", "November", "December")
_MONTH = "(" + "|".join(_MONTHS) + ")"
_FULL_DATE = re.compile(_MONTH + r" ([1-9][0-9]?),\s*([0-9]{4})\Z", re.ASCII)
_MONTH_DAY = re.compile(_MONTH + r" ([1-9][0-9]?),\Z", re.ASCII)
_QUARTER_END = re.compile(r"Quarter Ended " + _MONTH + r" ([1-9][0-9]?),\Z", re.ASCII)
_YEAR = re.compile(r"[0-9]{4}\Z", re.ASCII)
_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,4})\Z", re.ASCII)
_TENTH_OF_A_MILLION = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,4})\.[0-9]\Z", re.ASCII)
_UNITS = re.compile(
    r"\(In millions(?P<usd> of (?:U\.S\. dollars|US dollars|USD))?, "
    r"(?P<exception>except number of shares, which are reflected in thousands, and per-share amounts"
    r"|except number of shares which are reflected in thousands and per share amounts"
    r"|except per share amounts(?:, unaudited)?)\)\Z",
    re.ASCII,
)
_NVIDIA_UNITS = re.compile(r"\(In millions(?P<usd> of (?:U\.S\. dollars|US dollars|USD))?, except per share data\)\Z", re.ASCII)
# EDGAR full-submission wrapper around one exhibit: <DOCUMENT>/<TYPE>/<SEQUENCE>/<FILENAME>/<DESCRIPTION>/<TEXT>.
_ENVELOPE = re.compile(
    rb"\A<DOCUMENT>\r?\n<TYPE>(EX-99\.[123]|6-K)\r?\n<SEQUENCE>([1-9][0-9]{0,2})\r?\n"
    rb"<FILENAME>([A-Za-z0-9_.-]{1,200})\r?\n<DESCRIPTION>[^<>\r\n]{1,200}\r?\n<TEXT>\r?\n"
)
_ENVELOPE_END = re.compile(rb"\r?\n</TEXT>\r?\n</DOCUMENT>(?:\r?\n)?\Z")
_NESTED_ENVELOPE = re.compile(rb"(?:\A|\n)</?(?:DOCUMENT|TEXT)>\r?(?:\n|\Z)")


class _UnprovedHeadline(ValueError):
    pass


@dataclass(frozen=True)
class ReportedQuarterRevenue:
    """One quarter's reported revenue (in millions), with gross profit and cost when printed."""
    period_end: date
    amount: Decimal
    gross_profit: Decimal | None = None
    cost_of_revenue: Decimal | None = None


@dataclass(frozen=True)
class ReportedQuarterEPS:
    """One quarter's reported diluted earnings per share."""
    period_end: date
    amount: Decimal


@dataclass(frozen=True)
class ReportedDilutedEPS:
    """Diluted EPS for the reported quarter and the same quarter a year earlier."""
    current: ReportedQuarterEPS
    prior: ReportedQuarterEPS
    currency: str | None
    unit_label: str = "reported dollars per diluted share"


@dataclass(frozen=True)
class ReportedOperatingIncome:
    """Operating income, other income and pre-tax income for one quarter (Alphabet only).

    `operating + other == before_tax` is checked when the figures are re-verified.
    """
    operating: Decimal
    other: Decimal
    before_tax: Decimal


@dataclass(frozen=True)
class NVIDIAOutlook:
    """NVIDIA's next-quarter revenue and gross-margin outlook from the earnings release.

    Revenue midpoint is in millions with a plus-or-minus percent; margins are None
    when not printed in a supported form. `reported_fiscal_period` is the (year,
    quarter) the release reports, which must immediately precede the outlook quarter.
    """
    fiscal_year: int
    fiscal_quarter: int
    revenue_midpoint_millions: Decimal
    revenue_tolerance_percent: Decimal
    gross_margin_low: Decimal | None
    gross_margin_high: Decimal | None
    additional_week: bool
    excludes_china_data_center_compute: bool
    reported_fiscal_period: tuple[int, int] | None = None


@dataclass(frozen=True)
class CashDistribution:
    """A declared per-share cash dividend with its record and payment dates (NVIDIA only)."""
    amount: Decimal
    record_date: date
    payment_date: date


@dataclass(frozen=True)
class BroadcomGuidance:
    """Broadcom's next-quarter revenue guidance (millions) and optional non-GAAP operating margin."""
    fiscal_year: int
    fiscal_quarter: int
    target_period_end: date
    approximate_revenue_millions: Decimal
    non_gaap_operating_margin: Decimal | None


@dataclass(frozen=True)
class EarningsHeadline:
    """Everything read from one captured 8-K EX-99.1 earnings exhibit.

    Holds the source document, SHA-256 of the raw bytes, the current and prior-year
    quarter revenue (in millions; `scale` is 1,000,000) and the optional EPS,
    outlook, dividend, guidance and operating-income extras where supported.
    """
    source: IndexedDocument
    retrieved_at: str
    raw_sha256: str
    metric_label: str
    quarter_label: str
    current: ReportedQuarterRevenue
    prior: ReportedQuarterRevenue
    scale: int
    currency: str | None
    unit_label: str
    diluted_eps: ReportedDilutedEPS | None = None
    outlook: NVIDIAOutlook | None = None
    cash_distribution: CashDistribution | None = None
    broadcom_guidance: BroadcomGuidance | None = None
    income: tuple[ReportedOperatingIncome, ReportedOperatingIncome] | None = None


_QUARTER_ORDER = ("first", "second", "third", "fourth")
_NVIDIA_REPORTED_QUARTER = re.compile(
    r"NVIDIA Announces Financial Results for (First|Second|Third|Fourth) Quarter Fiscal ([0-9]{4})"
)
_NVIDIA_OUTLOOK = re.compile(
    r"NVIDIA['’]s outlook for the (first|second|third|fourth) quarter of fiscal ([0-9]{4})"
    r"(, which includes an additional week,)? is as follows:"
)
_CHINA_EXCLUSION = "NVIDIA is not assuming any Data Center compute revenue from China in its outlook."
_NVIDIA_REVENUE_GUIDANCE = re.compile(
    r"Revenue is expected to be \$([0-9]{1,4}(?:\.[0-9]{1,3})?) billion, plus or minus ([0-9]{1,2}(?:\.[0-9]{1,3})?)%\."
    r"( " + re.escape(_CHINA_EXCLUSION) + r")?"
)
_NVIDIA_MARGIN_GUIDANCE = re.compile(
    r"GAAP and non-GAAP gross margins are expected to be between ([0-9]{1,2}(?:\.[0-9]{1,3})?)%"
    r" and ([0-9]{1,2}(?:\.[0-9]{1,3})?)%\."
)
_NVIDIA_MARGIN_TOLERANCE = re.compile(
    r"GAAP and non-GAAP gross margins are expected to be ([0-9]{1,2}(?:\.[0-9]{1,3})?)%,"
    r" plus or minus ([0-9]{1,3}) basis points\."
)
_BROADCOM_HEADING = re.compile(r"(First|Second|Third|Fourth) Quarter Fiscal Year ([0-9]{4}) Business Outlook\Z")
_BROADCOM_TARGET = re.compile(r"Based on current business trends and conditions, the outlook for the (first|second|third|fourth) "
                              r"quarter of fiscal year ([0-9]{4}), ending " + _MONTH
                              + r" ([1-9][0-9]?), ([0-9]{4}), is expected to be as follows:\Z")
_BROADCOM_REVENUE = re.compile(r"(First|Second|Third|Fourth) quarter revenue guidance of approximately "
                               r"\$([0-9]{1,4}(?:\.[0-9]{1,3})?) billion(?:;|; and|\.)\Z")
_BROADCOM_MARGIN = re.compile(r"(First|Second|Third|Fourth) quarter non-GAAP operating income guidance of approximately "
                              r"([0-9]{1,2}(?:\.[0-9]{1,3})?) percent of projected revenue(?:;|\.)\Z")
_DIVIDEND_AMOUNT = r"(?:0|[1-9][0-9]{0,2})(?:\.[0-9]{1,6})?"
_NVIDIA_DIVIDEND = re.compile(
    r"NVIDIA will pay its next quarterly cash dividend of \$(" + _DIVIDEND_AMOUNT
    + r") per share on " + _MONTH + r" ([1-9][0-9]?), ([0-9]{4}), to all shareholders of record on "
    + _MONTH + r" ([1-9][0-9]?), ([0-9]{4})\."
)


def _distribution_dates(declared, record, paid):
    return declared <= record <= paid and (paid - declared).days <= 120


def _nvidia_cash_distribution(visible, filed):
    candidates = [line for line in visible.splitlines() if line.startswith("NVIDIA will pay its next quarterly cash dividend")]
    if len(candidates) != 1 or (match := _NVIDIA_DIVIDEND.fullmatch(candidates[0])) is None:
        return None
    amount = Decimal(match[1])
    try:
        paid = date(int(match[4]), _MONTHS.index(match[2]) + 1, int(match[3]))
        record = date(int(match[7]), _MONTHS.index(match[5]) + 1, int(match[6]))
    except ValueError:
        return None
    return CashDistribution(amount, record, paid) if 0 < amount <= 100 and _distribution_dates(filed, record, paid) else None


def verified_cash_distribution(symbol, published, revenue, dividend, now):
    """Re-check a stored NVDA dividend record against its revenue record; return it or None.

    The record must have exactly the expected keys, the same exhibit and reported
    quarter, a retrieval time between filing and `now`, and record/payment dates
    no more than 120 days after the filing.
    """
    required = {"schema_version", "exhibit_url", "source_sha256", "retrieved_at", "currency", "reported_period_end",
                "amount_per_share", "record_date", "payment_date"}
    if (symbol != "NVDA" or not isinstance(dividend, dict) or set(dividend) != required or not isinstance(revenue, dict)
            or dividend["schema_version"] != "sec-quarterly-cash-distribution-v1" or dividend["currency"] != "USD"
            or dividend["exhibit_url"] != revenue.get("exhibit_url")
            or not isinstance(dividend["source_sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", dividend["source_sha256"])
            or not isinstance(dividend["amount_per_share"], str) or not re.fullmatch(_DIVIDEND_AMOUNT, dividend["amount_per_share"])
            or not all(isinstance(dividend[key], str) and re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", dividend[key])
                       for key in ("record_date", "payment_date"))):
        return None
    try:
        issued = _stamp(published, allow_date=True)
        if (dividend["reported_period_end"] != revenue["current"]["period_end"]
                or not issued <= _stamp(dividend["retrieved_at"]) <= now or not 0 < Decimal(dividend["amount_per_share"]) <= 100
                or not _distribution_dates(issued.date(), date.fromisoformat(dividend["record_date"]),
                                           date.fromisoformat(dividend["payment_date"]))):
            return None
    except (KeyError, TypeError, ValueError):
        return None
    return dividend


def _next_fiscal_period(year, quarter):
    return (year + 1, 1) if quarter == 4 else (year, quarter + 1)


def _nvidia_outlook(visible, filed_year):
    lines = visible.splitlines()
    anchors = [index for index, line in enumerate(lines) if line == "Outlook"]
    if len(anchors) != 1:
        return None
    start = anchors[0] + 1
    limit = min(len(lines), start + 14)
    end = next((index for index in range(start, limit) if lines[index] == "Highlights"), limit)
    if start >= end or end == limit:
        return None
    heading = _NVIDIA_OUTLOOK.fullmatch(lines[start])
    if heading is None:
        return None
    revenue_rows, margin_rows = [], []
    for line in lines[start + 1:end]:
        item = line.removeprefix("•").strip()
        if item.startswith("Revenue is expected"):
            revenue_rows.append(_NVIDIA_REVENUE_GUIDANCE.fullmatch(item))
        if item.startswith("GAAP and non-GAAP gross margins"):
            margin_rows.append(item)
    if len(revenue_rows) != 1 or revenue_rows[0] is None:
        return None
    revenue = revenue_rows[0]
    fiscal_year = int(heading[2])
    midpoint = Decimal(revenue[1]) * 1000
    tolerance = Decimal(revenue[2])
    if not (filed_year <= fiscal_year <= filed_year + 1 and midpoint > 0 and 0 < tolerance <= 25):
        return None
    low, high = None, None
    if len(margin_rows) == 1:
        if interval := _NVIDIA_MARGIN_GUIDANCE.fullmatch(margin_rows[0]):
            low, high = map(Decimal, interval.groups())
        elif spread := _NVIDIA_MARGIN_TOLERANCE.fullmatch(margin_rows[0]):
            center, basis_points = map(Decimal, spread.groups())
            low, high = center - basis_points / 100, center + basis_points / 100
        if low is not None and not 0 < low <= high <= 100:
            low, high = None, None
    fiscal_quarter = _QUARTER_ORDER.index(heading[1]) + 1
    titles = [match for line in lines[:anchors[0]] if (match := _NVIDIA_REPORTED_QUARTER.fullmatch(line))]
    reported = None
    if len(titles) == 1:
        reported = int(titles[0][2]), _QUARTER_ORDER.index(titles[0][1].lower()) + 1
        if _next_fiscal_period(*reported) != (fiscal_year, fiscal_quarter):
            return None
    return NVIDIAOutlook(fiscal_year, fiscal_quarter, midpoint, tolerance,
                         low, high, heading[3] is not None, revenue[3] is not None, reported)


def _broadcom_guidance(visible, reported_end, filed):
    lines = visible.splitlines()
    headings = [(i, match) for i, line in enumerate(lines) if (match := _BROADCOM_HEADING.fullmatch(line)) is not None]
    if len(headings) != 1:
        return None
    position, heading = headings[0]
    section = lines[position + 1:position + 7]
    if not section or (target := _BROADCOM_TARGET.fullmatch(section[0])) is None:
        return None
    if (heading[1].lower(), heading[2]) != (target[1], target[2]):
        return None
    try:
        end = date(int(target[5]), _MONTHS.index(target[3]) + 1, int(target[4]))
    except ValueError:
        return None
    fiscal_year = int(heading[2])
    # The guided quarter must be the next one: roughly 13 weeks (77-105 days) after the reported quarter.
    if not (filed < end and 77 <= (end - reported_end).days <= 105 and end.year <= fiscal_year <= end.year + 1):
        return None
    guidance = []
    for row in section[1:]:
        if not row.startswith("•"):
            break
        guidance.append(row[1:].strip())
    revenue = [_BROADCOM_REVENUE.fullmatch(row) for row in guidance if " quarter revenue guidance" in row]
    if len(revenue) != 1 or revenue[0] is None or revenue[0][1] != heading[1] or Decimal(revenue[0][2]) <= 0:
        return None
    margin = [_BROADCOM_MARGIN.fullmatch(row) for row in guidance if "quarter non-GAAP operating income guidance" in row]
    related = len(margin) == 1 and margin[0] is not None and margin[0][1] == heading[1]
    non_gaap = Decimal(margin[0][2]) if related and 0 < Decimal(margin[0][2]) <= 100 else None
    return BroadcomGuidance(fiscal_year, _QUARTER_ORDER.index(target[1]) + 1, end, Decimal(revenue[0][2]) * 1000, non_gaap)


def verified_broadcom_guidance(symbol, published, revenue, guidance, now):
    """Re-check a stored AVGO guidance record against its revenue record; return it or None.

    Requires the same exhibit and currency, a target quarter ending 77-105 days
    after the reported quarter, and well-formed revenue and margin strings.
    """
    fields = {"schema_version", "exhibit_url", "source_sha256", "retrieved_at", "currency", "reported_period_end",
              "fiscal_year", "fiscal_quarter", "target_period_end", "approximate_revenue_millions", "non_gaap_operating_margin"}
    if (symbol != "AVGO" or not isinstance(revenue, dict) or not isinstance(guidance, dict) or set(guidance) != fields
            or guidance["schema_version"] != "sec-broadcom-quarterly-guidance-v1" or guidance["currency"] != "USD"
            or guidance["currency"] != revenue.get("currency") or guidance["exhibit_url"] != revenue.get("exhibit_url")
            or not isinstance(guidance["source_sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", guidance["source_sha256"])
            or not all(type(guidance[field]) is int for field in ("fiscal_year", "fiscal_quarter"))):
        return None
    try:
        filed = _stamp(published, allow_date=True)
        checked = _stamp(guidance["retrieved_at"])
        current, end = (date.fromisoformat(guidance[field]) for field in ("reported_period_end", "target_period_end"))
        estimate = guidance["approximate_revenue_millions"]
        margin = guidance["non_gaap_operating_margin"]
        if (end.isoformat() != guidance["target_period_end"] or current.isoformat() != guidance["reported_period_end"]
                or guidance["reported_period_end"] != revenue["current"]["period_end"]
                or not filed <= checked <= now or not filed.date() < end or not 77 <= (end - current).days <= 105
                or not 1 <= guidance["fiscal_quarter"] <= 4 or not end.year <= guidance["fiscal_year"] <= end.year + 1
                or not isinstance(estimate, str) or not re.fullmatch(r"[1-9][0-9]{0,6}(?:\.[0-9]{1,3})?", estimate)
                or (margin is not None and (not isinstance(margin, str) or not re.fullmatch(r"[0-9]{1,3}(?:\.[0-9]{1,3})?", margin)
                                           or not 0 < Decimal(margin) <= 100))):
            return None
    except (TypeError, KeyError, ValueError):
        return None
    return guidance


def verified_outlook(symbol, published, revenue, outlook, now):
    """An optional outlook must match the same original earnings document as the reported period."""
    required = {"schema_version", "exhibit_url", "source_sha256", "retrieved_at", "currency", "fiscal_year", "fiscal_quarter",
                "reported_period_end", "revenue_midpoint_millions", "revenue_tolerance_percent", "gross_margin_low", "gross_margin_high",
                "additional_week", "excludes_china_data_center_compute"}
    reported = {"reported_fiscal_year", "reported_fiscal_quarter"}
    if (symbol != "NVDA" or not isinstance(outlook, dict) or set(outlook) not in (required, required | reported) or not isinstance(revenue, dict)
            or outlook["schema_version"] != "sec-nvidia-quarterly-outlook-v1" or outlook["currency"] not in (None, "USD")
            or outlook["currency"] != revenue.get("currency")
            or outlook["exhibit_url"] != revenue.get("exhibit_url")
            or not isinstance(outlook["source_sha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", outlook["source_sha256"])
            or not all(type(outlook[key]) is bool for key in ("additional_week", "excludes_china_data_center_compute"))
            or not all(type(outlook[key]) is int for key in ("fiscal_year", "fiscal_quarter"))):
        return None

    def number(value):
        if isinstance(value, str) and re.fullmatch(r"(?:0|[1-9][0-9]{0,7})(?:\.[0-9]{1,4})?", value, re.ASCII):
            return Decimal(value)
        raise ValueError("The outlook amount must be an unambiguous decimal.")

    try:
        issued = _stamp(published, allow_date=True)
        checked = _stamp(outlook["retrieved_at"])
        reported_end = revenue["current"]["period_end"]
        midpoint = number(outlook["revenue_midpoint_millions"])
        tolerance = number(outlook["revenue_tolerance_percent"])
        margins = (outlook["gross_margin_low"], outlook["gross_margin_high"])
        if (outlook["reported_period_end"] != reported_end or not issued <= checked <= now
                or not issued.year <= outlook["fiscal_year"] <= issued.year + 1
                or not 1 <= outlook["fiscal_quarter"] <= 4 or not midpoint > 0 or not 0 < tolerance <= 25):
            return None
        if margins != (None, None) and not 0 < number(margins[0]) <= number(margins[1]) <= 100:
            return None
        if reported <= outlook.keys():
            year, quarter = outlook["reported_fiscal_year"], outlook["reported_fiscal_quarter"]
            if (type(year) is not int or type(quarter) is not int or not 1 <= quarter <= 4
                    or _next_fiscal_period(year, quarter) != (outlook["fiscal_year"], outlook["fiscal_quarter"])):
                return None
    except (KeyError, TypeError, ValueError):
        return None
    return outlook


@dataclass(frozen=True)
class _Row:
    width: int
    cells: dict[tuple[int, int], str]


class _StatementParser(_VisibleTextParser):
    """Select the named consolidated statement and preserve visible cell spans."""

    def __init__(self, issuer, heading, *, width=_TABLE_WIDTH, audit_label_offset=0, ignore_hidden_padding=False):
        super().__init__()
        self.issuer, self.heading = issuer, heading
        self.maximum_width = width
        self.audit_label_offset = audit_label_offset
        self.ignore_hidden_padding = ignore_hidden_padding
        self.unit_label = None
        self.rows = []
        self.in_statement = False
        self.row = None
        self.cell = None
        self.width = 0
        self.hidden_padding = False
        self.table_depth = 0

    def handle_starttag(self, tag, attrs):
        """Enter the statement table once its issuer/heading/unit lines are seen; open rows and cells."""
        super().handle_starttag(tag, attrs)
        if self.hidden:
            if not self.in_statement:
                return
            if (tag == "td" and self.row is not None and self.cell is None
                    and len(attrs) == 2 and dict(attrs) == {"colspan": "3", "style": "display:none"}):
                # Supported statement layouts use strictly empty Wdesk padding cells.
                span = 0 if self.ignore_hidden_padding else 3
                if self.width + span > self.maximum_width:
                    raise _UnprovedHeadline("The hidden padding exceeds the table width.")
                self.cell, self.hidden_padding = (tag, span, [], True), True
            elif tag in _TABLE_TAGS or (self.cell is not None and self.cell[3]):
                raise _UnprovedHeadline("Hidden table structure prevents column binding.")
            return
        if tag == "table":
            self.table_depth += 1
            if self.in_statement:
                raise _UnprovedHeadline("Nested financial tables are unsupported.")
            context = [
                " ".join(line.split())
                for line in "".join(self.parts[-100:])[-1600:].splitlines()
                if line.strip()
            ]
            if self.audit_label_offset:
                if len(context) < self.audit_label_offset or context[-self.audit_label_offset].casefold() != "(unaudited)":
                    return
                del context[-self.audit_label_offset]
            if len(context) >= 3 and context[-2] == self.heading:
                if context[-3] != self.issuer or self.unit_label is not None or self.table_depth != 1:
                    raise _UnprovedHeadline("The consolidated statement is ambiguous.")
                self.unit_label = context[-1]
                self.in_statement = True
        elif self.in_statement and tag == "tr":
            if self.row is not None or len(self.rows) >= 128:
                raise _UnprovedHeadline("The statement has ambiguous or oversized rows.")
            self.row, self.width, self.hidden_padding = {}, 0, False
        elif self.in_statement and tag in {"td", "th"}:
            dimensions = [(name, value) for name, value in attrs if name in {"colspan", "rowspan"}]
            values = dict(dimensions)
            span = values.get("colspan", "1")
            if (self.row is None or self.cell is not None or (self.hidden_padding and not self.ignore_hidden_padding)
                    or len(values) != len(dimensions)
                    or values.get("rowspan", "1") != "1" or not isinstance(span, str)
                    or not re.fullmatch(r"[1-9][0-9]?", span, re.ASCII)
                    or self.width + int(span) > self.maximum_width):
                raise _UnprovedHeadline("The statement has unsupported cell geometry.")
            self.cell = (tag, int(span), [], False)

    def handle_data(self, data):
        """Collect visible text for the open cell; hidden padding cells must stay empty."""
        super().handle_data(data)
        if self.cell is not None:
            if self.cell[3] and data.strip():
                raise _UnprovedHeadline("Hidden padding cannot contain revenue or header text.")
            if not self.hidden:
                self.cell[2].append(data)

    def handle_endtag(self, tag):
        """Close cells and rows, recording each non-empty cell by its (start, end) column span."""
        hidden_cell = self.cell is not None and self.cell[3] and tag == "td"
        if not self.hidden or hidden_cell:
            if self.in_statement and tag in {"td", "th"}:
                if self.cell is None or self.row is None or tag != self.cell[0]:
                    raise _UnprovedHeadline("The statement has an unmatched cell.")
                _, span, parts, _ = self.cell
                end = self.width + span
                text = " ".join("".join(parts).split())
                if len(text) > 500:
                    raise _UnprovedHeadline("A statement cell is oversized.")
                if text:
                    self.row[self.width, end] = text
                self.width, self.cell = end, None
            elif self.in_statement and tag == "tr":
                if self.row is None or self.cell is not None or not (self.width or self.hidden_padding):
                    raise _UnprovedHeadline("The statement row is incomplete.")
                self.rows.append(_Row(self.width, self.row))
                self.row = None
            elif tag == "table":
                if self.in_statement and (self.row is not None or self.cell is not None):
                    raise _UnprovedHeadline("The statement table is incomplete.")
                self.in_statement = False
                self.table_depth -= 1
                if self.table_depth < 0:
                    raise _UnprovedHeadline("The document has unmatched tables.")
        super().handle_endtag(tag)


def _check_exhibit(source, response, retrieved_at):
    if (not isinstance(source, IndexedDocument) or source.filing.cik not in _STATEMENTS
            or source.filing.form != "8-K" or source.selection.document_type != "EX-99.1"
            or not isinstance(response, FetchResponse) or type(response.status) is not int or response.status != 200
            or response.final_url != source.source_url or type(response.body) is not bytes
            or not 0 < len(response.body) <= _MAX_EXHIBIT_BYTES
            or not isinstance(response.content_type, str) or not isinstance(response.content_encoding, str)
            or response.content_encoding.strip().lower() not in {"", "identity"}
            or _stamp(retrieved_at) < _stamp(source.index_retrieved_at)):
        raise _UnprovedHeadline("A bounded, exact SEC earnings exhibit response is required.")
    return _exhibit_html(response, source.selection.sequence, source.selection.filename)


def _exhibit_html(response, sequence, filename, *, document_type="EX-99.1"):
    start = _ENVELOPE.match(response.body)
    end = _ENVELOPE_END.search(response.body)
    if (start is None or end is None or start.end() >= end.start()
            or start.groups() != (document_type.encode("ascii"), str(sequence).encode("ascii"), filename.encode("ascii"))):
        raise _UnprovedHeadline("The exhibit envelope conflicts with the bound index selection.")
    body = response.body[start.end():end.start()]
    if _NESTED_ENVELOPE.search(body):
        raise _UnprovedHeadline("The response contains more than one exhibit envelope.")
    return _decode_html(body, response.content_type)


def _quarter_headers(groups, periods, *, apple):
    label = groups.cells.get(_QUARTER_GROUP, "")
    totals = groups.cells.get(_TOTALS_GROUP)
    count = 4 if totals is not None else 2
    if (set(groups.cells) != ({_QUARTER_GROUP, _TOTALS_GROUP} if count == 4 else {_QUARTER_GROUP})
            or groups.width != (_TABLE_WIDTH if count == 4 else 18)
            or periods.width != _TABLE_WIDTH or set(periods.cells) != set(_PERIOD_COLUMNS[:count])):
        raise _UnprovedHeadline("The fiscal groups and period columns are ambiguous.")
    labels = [periods.cells[column] for column in _PERIOD_COLUMNS[:count]]
    if count == 4 and labels[:2] != labels[2:]:
        raise _UnprovedHeadline("The cumulative period ends do not match the quarter-end headers.")
    if apple:
        if (label != "Three Months Ended"
                or totals not in {None, "Six Months Ended", "Nine Months Ended", "Twelve Months Ended"}):
            raise _UnprovedHeadline("The Apple period labels do not establish a quarter.")
        parsed = [_FULL_DATE.fullmatch(value) for value in labels[:2]]
        if any(value is None for value in parsed):
            raise _UnprovedHeadline("Apple's printed quarter-end dates are required.")
        ends = tuple(date(int(value[3]), _MONTHS.index(value[1]) + 1, int(value[2])) for value in parsed)
    else:
        month_day = _QUARTER_END.fullmatch(label)
        if month_day is None or any(not _YEAR.fullmatch(value) for value in labels[:2]):
            raise _UnprovedHeadline("Alphabet's printed quarter-end and year headers are required.")
        month, day = _MONTHS.index(month_day[1]) + 1, int(month_day[2])
        if (month, day) not in {(3, 31), (6, 30), (9, 30), (12, 31)}:
            raise _UnprovedHeadline("Alphabet's quarter-end is outside the supported layout.")
        suffix = f"{month_day[1]} {day},"
        prefixes = ("Year Ended ",) if month == 12 else ("Year To Date ", "Year to Date ")
        if totals is not None and totals not in {prefix + suffix for prefix in prefixes}:
            raise _UnprovedHeadline("Alphabet's cumulative group conflicts with its quarter header.")
        ends = tuple(date(int(year), month, day) for year in labels[:2])
    return label, ends, count


def _amounts(row, label, count, *, dollars, width=_TABLE_WIDTH, period_columns=_PERIOD_COLUMNS,
             number_pattern=_AMOUNT, label_start=0, label_end=None, accounting=False):
    offsets = [column[0] for column in period_columns[:count]]
    symbols = {(offset, offset + 1): "$" for offset in offsets} if dollars else {}
    columns = [(offset + int(dollars), offset + 2) for offset in offsets]
    expected = {(label_start, period_columns[0][0] if label_end is None else label_end): label, **symbols}
    if (row.width != width or set(row.cells) != (set(expected) | set(columns))
            or any(row.cells[coord] != text for coord, text in expected.items())):
        raise _UnprovedHeadline("The statement values do not occupy the exact reported columns.")
    amounts = [row.cells[column] for column in columns]
    parsed = []
    for value in amounts:
        if accounting and value == "—":
            parsed.append(Decimal(0))
            continue
        negative = accounting and value.startswith("(") and value.endswith(")")
        digits = value[1:-1] if negative else value
        if not number_pattern.fullmatch(digits):
            raise _UnprovedHeadline("The reported values must use the supported number format.")
        amount = Decimal(digits.replace(",", ""))
        parsed.append(-amount if negative else amount)
    return tuple(parsed)


def _quarter_pair(ends, amounts, *, current_index):
    prior_index = 1 - current_index
    current = ReportedQuarterRevenue(ends[current_index], amounts[current_index])
    prior = ReportedQuarterRevenue(ends[prior_index], amounts[prior_index])
    if current.period_end.year != prior.period_end.year + 1 or not 357 <= (current.period_end - prior.period_end).days <= 372:
        raise _UnprovedHeadline("The printed quarter ends are outside the supported year-over-year pairing.")
    return current, prior


def _extract_table(parser, *, apple, metric_label):
    if parser.in_statement or parser.table_depth or parser.unit_label is None:
        raise _UnprovedHeadline("No complete consolidated statement was verified.")
    units = _UNITS.fullmatch(parser.unit_label)
    if units is None or apple != units["exception"].startswith("except number of shares"):
        raise _UnprovedHeadline("The income statement's million-unit header is required.")
    rows = [row for row in parser.rows if row.cells]
    matches = [index for index, row in enumerate(rows) if metric_label in row.cells.values()]
    if len(matches) != 1 or matches[0] not in ((5,) if apple else (2, 3)):
        raise _UnprovedHeadline("A unique revenue row below the known period headers is required.")
    metric = matches[0]
    if any(row.width != _TABLE_WIDTH for row in rows[1:]):
        raise _UnprovedHeadline("The statement rows have inconsistent widths.")
    label, ends, count = _quarter_headers(rows[0], rows[1], apple=apple)
    amounts = _amounts(rows[metric], metric_label, count, dollars=not apple)
    if apple:
        if rows[2].cells != {(0, 3): "Net sales:"}:
            raise _UnprovedHeadline("The Apple revenue row must belong to net sales.")
        products = _amounts(rows[3], "Products", count, dollars=True)
        services = _amounts(rows[4], "Services", count, dollars=False)
        if any(int(product) + int(service) != int(total) for product, service, total in zip(products, services, amounts)):
            raise _UnprovedHeadline("Apple's consolidated net sales do not agree with the supporting rows.")
    elif metric == 3:
        if count != 4 or rows[2].cells != {(3, 12): "(unaudited)", (21, 24): "(unaudited)"}:
            raise _UnprovedHeadline("Alphabet's supplemental statement header is ambiguous.")
    current, prior = _quarter_pair(ends, amounts, current_index=0 if apple else 1)
    if apple and (margin := _apple_gross_profit(rows, metric, count, amounts)) is not None:
        costs, profits = margin
        current = replace(current, gross_profit=profits[0], cost_of_revenue=costs[0])
        prior = replace(prior, gross_profit=profits[1], cost_of_revenue=costs[1])
    return label, current, prior, "USD" if units["usd"] is not None else None


def _apple_gross_profit(rows, revenue_index, count, sales):
    """Use Apple's adjacent cost and gross-profit rows only if all printed columns reconcile."""
    offset = revenue_index + 1
    if len(rows) < offset + 5 or rows[offset].cells != {(0, 3): "Cost of sales:"}:
        return None
    try:
        products, services, costs, profits = (
            _amounts(row, label, count, dollars=False)
            for row, label in zip(rows[offset + 1:offset + 5], ("Products", "Services", "Total cost of sales", "Gross margin"))
        )
    except _UnprovedHeadline:
        return None
    if not all(product + service == cost and sales_total - cost == gross
               for product, service, cost, sales_total, gross in zip(products, services, costs, sales, profits)):
        return None
    return costs, profits


def _alphabet_operating_income(parser):
    rows = [row for row in parser.rows if row.cells]
    labels = ("Income from operations", "Other income (expense), net", "Income before income taxes")
    positions = [[index for index, row in enumerate(rows) if row.cells.get((0, 3)) == label] for label in labels]
    if any(len(matches) != 1 for matches in positions):
        return None
    first = positions[0][0]
    if [matches[0] for matches in positions] != list(range(first, first + 3)):
        return None
    try:
        _, _, count = _quarter_headers(rows[0], rows[1], apple=False)
        operating, other, pretax = (_amounts(row, label, count, dollars=False, accounting=True)
                                     for row, label in zip(rows[first:first + 3], labels))
    except _UnprovedHeadline:
        return None
    if any(operations + non_operating != combined for operations, non_operating, combined in zip(operating, other, pretax)):
        return None
    # Alphabet's table prints the prior year before the current year.
    return (ReportedOperatingIncome(operating[1], other[1], pretax[1]),
            ReportedOperatingIncome(operating[0], other[0], pretax[0]))


_APPLE_CATEGORY_HEADING = "(1) Net sales by category:"
_APPLE_REGION_HEADING = "(1) Net sales by reportable segment:"
_APPLE_REGIONS = (("americas", "Americas"), ("europe", "Europe"), ("greater_china", "Greater China"),
                  ("japan", "Japan"), ("rest_of_asia_pacific", "Rest of Asia Pacific"))


def apple_earnings_revenue_categories(response, *, filename, sequence):
    """Read the category footnote against the same statement's printed column groups."""
    fields = (("iphone", "iPhone"), ("mac", "Mac"), ("ipad", "iPad"),
              ("wearables_home_accessories", "Wearables, Home and Accessories"), ("services", "Services"))
    return _apple_sales_breakdown(response, filename, sequence, _APPLE_CATEGORY_HEADING, fields)


def apple_earnings_revenue_regions(response, *, filename, sequence):
    """Read the geographic segment footnote from the same consolidated statement."""
    return _apple_sales_breakdown(response, filename, sequence, _APPLE_REGION_HEADING, _APPLE_REGIONS,
                                  following=_APPLE_CATEGORY_HEADING)


def _apple_filed_statement(response, filename, sequence):
    html = _exhibit_html(response, sequence, filename)
    issuer, heading, label = _STATEMENTS[_APPLE]
    parser = _StatementParser(issuer, heading)
    parser.feed(html)
    parser.close()
    _reject_block_page(html, parser.visible_text())
    _, current, prior, _ = _extract_table(parser, apple=True, metric_label=label)
    rows = [row for row in parser.rows if row.cells]
    _, _, count = _quarter_headers(rows[0], rows[1], apple=True)
    return rows, count, (current.period_end.isoformat(), prior.period_end.isoformat()), label


def apple_earnings_product_service_profit(response, *, filename, sequence):
    """Read revenue and cost of sales with the consolidated gross-profit control."""
    rows, count, dates, consolidated_sales = _apple_filed_statement(response, filename, sequence)
    if len(rows) < 11 or rows[6].cells != {(0, 3): "Cost of sales:"}:
        raise _UnprovedHeadline("Apple's cost-of-sales section could not be verified.")
    fields = {
        "products_sales": (3, "Products", True), "services_sales": (4, "Services", False),
        "sales": (5, consolidated_sales, False), "products_cost": (7, "Products", False),
        "services_cost": (8, "Services", False), "cost": (9, "Total cost of sales", False),
        "gross_profit": (10, "Gross margin", False),
    }
    amounts = {field: _amounts(rows[index], title, count, dollars=dollars)
               for field, (index, title, dollars) in fields.items()}
    return dates, tuple({field: values[index] * 1_000_000 for field, values in amounts.items()} for index in range(count))


def _apple_sales_breakdown(response, filename, sequence, footnote, fields, *, following=None):
    rows, count, dates, label = _apple_filed_statement(response, filename, sequence)
    marker = {(0, 3): footnote}
    matches = [index for index, row in enumerate(rows) if row.cells == marker]
    if len(matches) != 1:
        raise _UnprovedHeadline("A unique Apple sales footnote is required.")
    end = matches[0] + len(fields) + 1
    if (end >= len(rows) or (following is None and end != len(rows) - 1)
            or (following is not None and (end + 1 >= len(rows) or rows[end + 1].cells != {(0, 3): following}))):
        raise _UnprovedHeadline("A complete Apple sales footnote is required.")
    values = {field: _amounts(rows[matches[0] + offset], title, count, dollars=offset == 1)
              for offset, (field, title) in enumerate(fields, start=1)}
    totals = _amounts(rows[end], "Total net sales", count, dollars=True)
    if (totals != _amounts(rows[5], label, count, dollars=False)
            or any(sum(amounts) != total for amounts, total in zip(zip(*values.values()), totals))):
        raise _UnprovedHeadline("Apple's sales footnote does not reconcile to net sales.")
    return dates, tuple(
        (totals[index] * 1_000_000, {field: amounts[index] * 1_000_000 for field, amounts in values.items()})
        for index in range(2)
    )


def _nvidia_periods(group, month_days, years=None):
    quarter = "Three Months Ended"
    cumulative = group.cells.get(_NVIDIA_TOTALS_GROUP)
    groups = {_NVIDIA_QUARTER_GROUP: quarter}
    if cumulative is not None:
        groups[_NVIDIA_TOTALS_GROUP] = cumulative
    # The quarter-only group row has less trailing padding than its date and amount rows.
    if (group.cells != groups or cumulative not in {None, "Six Months Ended", "Nine Months Ended", "Twelve Months Ended"}
            or group.width != (24 if cumulative is None else _NVIDIA_TABLE_WIDTH)):
        raise _UnprovedHeadline("NVIDIA's quarter and cumulative headers are ambiguous.")
    columns = _NVIDIA_PERIOD_COLUMNS[:2] if cumulative is None else _NVIDIA_PERIOD_COLUMNS
    date_rows = (month_days,) if years is None else (month_days, years)
    if any(row.width != _NVIDIA_TABLE_WIDTH or set(row.cells) != set(columns) for row in date_rows):
        raise _UnprovedHeadline("NVIDIA's printed dates must identify the same columns.")

    dates = []
    for column in columns:
        printed = month_days.cells[column]
        full_date = printed if years is None else f"{printed} {years.cells[column]}"
        parsed = _FULL_DATE.fullmatch(full_date)
        if parsed is None:
            raise _UnprovedHeadline("NVIDIA's full printed quarter dates are required.")
        dates.append(date(int(parsed[3]), _MONTHS.index(parsed[1]) + 1, int(parsed[2])))
    if cumulative is not None and dates[:2] != dates[2:]:
        raise _UnprovedHeadline("NVIDIA's cumulative dates do not match its quarterly dates.")
    return quarter, tuple(dates[:2]), len(columns)


def _nvidia_revenue_index(rows):
    matches = [index for index, row in enumerate(rows) if "Revenue" in row.cells.values()]
    if len(matches) != 1 or matches[0] not in {2, 3} or len(rows) < matches[0] + 3:
        raise _UnprovedHeadline("The consolidated statement must have one revenue row after its period headers.")
    return matches[0]


def _extract_nvidia_table(parser):
    if parser.in_statement or parser.table_depth or parser.unit_label is None:
        raise _UnprovedHeadline("No complete consolidated NVIDIA statement was verified.")
    units = _NVIDIA_UNITS.fullmatch(parser.unit_label)
    if units is None:
        raise _UnprovedHeadline("The NVIDIA consolidated income statement's unit is required.")
    rows = [row for row in parser.rows if row.cells]
    index = _nvidia_revenue_index(rows)
    label, ends, count = _nvidia_periods(*rows[:index])
    geometry = {"width": _NVIDIA_TABLE_WIDTH, "period_columns": _NVIDIA_PERIOD_COLUMNS}
    amounts = _amounts(rows[index], "Revenue", count, dollars=True, **geometry)
    costs = _amounts(rows[index + 1], "Cost of revenue", count, dollars=False, **geometry)
    profits = _amounts(rows[index + 2], "Gross profit", count, dollars=False, **geometry)
    if any(revenue - cost != profit for revenue, cost, profit in zip(amounts, costs, profits)):
        raise _UnprovedHeadline("NVIDIA's reported revenue, cost and gross profit do not reconcile.")
    current, prior = _quarter_pair(ends, amounts, current_index=0)
    current = replace(current, gross_profit=profits[0], cost_of_revenue=costs[0])
    prior = replace(prior, gross_profit=profits[1], cost_of_revenue=costs[1])
    return label, current, prior, "USD" if units["usd"] is not None else None


_PER_SHARE_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,4})\.[0-9]{2}\Z", re.ASCII)


def _confirmed_eps(ends, diluted, net_millions, diluted_shares, currency, *, current_index, shares_per_million=1):
    # Allow half a displayed unit for both net income and shares, and half a cent for EPS.
    for eps, net, shares in zip(diluted, net_millions, diluted_shares):
        bound = shares * Decimal("0.005") + Decimal(shares_per_million) / 2 + abs(eps) / 2
        if shares <= 0 or abs(eps * shares - net * shares_per_million) > bound:
            return None
    prior_index = 1 - current_index
    return ReportedDilutedEPS(ReportedQuarterEPS(ends[current_index], diluted[current_index]),
                              ReportedQuarterEPS(ends[prior_index], diluted[prior_index]), currency)


def _apple_diluted_eps(parser, currency):
    """Read the diluted row inside EPS, distinct from basic EPS and share counts.

    Printed net income and diluted share counts corroborate the printed cent values.
    Never use the quotient as a substitute for an absent EPS disclosure.
    """
    rows = [row for row in parser.rows if row.cells]
    headers = [i for i, row in enumerate(rows) if row.cells == {(0, 3): "Earnings per share:"}]
    if len(headers) != 1:
        return None
    i = headers[0]
    if (not 1 <= i < len(rows) - 5 or rows[i + 3].cells != {(0, 3): "Shares used in computing earnings per share:"}
            or sum(row.cells.get((0, 3)) == "Diluted" for row in rows) != 2):
        return None
    try:
        _, ends, count = _quarter_headers(rows[0], rows[1], apple=True)
        net_millions = _amounts(rows[i - 1], "Net income", count, dollars=True)
        _amounts(rows[i + 1], "Basic", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        diluted = _amounts(rows[i + 2], "Diluted", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        _amounts(rows[i + 4], "Basic", count, dollars=False)
        shares_thousands = _amounts(rows[i + 5], "Diluted", count, dollars=False)
    except _UnprovedHeadline:
        return None
    return _confirmed_eps(ends, diluted, net_millions, shares_thousands, currency, current_index=0, shares_per_million=1000)


def _nvidia_diluted_eps(parser, currency):
    rows = [row for row in parser.rows if row.cells]
    headers = [i for i, row in enumerate(rows) if row.cells == {(0, 9): "Net income per share:"}]
    if len(headers) != 1 or not 1 <= headers[0] < len(rows) - 5:
        return None
    i = headers[0]
    if sum(row.cells.get((3, 9)) == "Diluted" for row in rows) != 2:
        return None
    try:
        _, ends, count = _nvidia_periods(*rows[:_nvidia_revenue_index(rows)])
        shares_header = {(0, 18 if count == 2 else 30): "Weighted average shares used in per share computation:"}
        if rows[i + 3].cells != shares_header:
            return None
        geometry = {"width": _NVIDIA_TABLE_WIDTH, "period_columns": _NVIDIA_PERIOD_COLUMNS}
        net = _amounts(rows[i - 1], "Net income", count, dollars=True, **geometry)
        _amounts(rows[i + 1], "Basic", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT, label_start=3, **geometry)
        diluted = _amounts(rows[i + 2], "Diluted", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT, label_start=3, **geometry)
        _amounts(rows[i + 4], "Basic", count, dollars=False, label_start=3, **geometry)
        shares = _amounts(rows[i + 5], "Diluted", count, dollars=False, label_start=3, **geometry)
    except _UnprovedHeadline:
        return None
    return _confirmed_eps(ends, diluted, net, shares, currency, current_index=0)


def _alphabet_diluted_eps(parser, currency):
    rows = [row for row in parser.rows if row.cells]
    bases = {
        "net income per common share": ("Net income available to common stockholders", ("net income per common share",)),
        "net income per share": ("Net income", ("net income per share", "earnings per share")),
        "earnings per share": ("Net income", ("earnings per share",)),
        "earnings per share of Class A, Class B, and Class C stock": ("Net income", ("earnings per share",)),
    }
    labels = {f"Diluted {basis}": basis for basis in bases}
    matches = [i for i, row in enumerate(rows) if row.cells.get((0, 3)) in labels]
    if len(matches) != 1 or not 2 <= matches[0] < len(rows) - 2:
        return None
    i = matches[0]
    basis = labels[rows[i].cells[(0, 3)]]
    net_label, share_bases = bases[basis]
    share_basis = next((name for name in share_bases
                        if rows[i + 1].cells.get((0, 3)) == f"Number of shares used in basic {name} calculation"
                        and rows[i + 2].cells.get((0, 3)) == f"Number of shares used in diluted {name} calculation"), None)
    if share_basis is None:
        return None
    try:
        _, ends, count = _quarter_headers(rows[0], rows[1], apple=False)
        net = _amounts(rows[i - 2], net_label, count, dollars=True)
        _amounts(rows[i - 1], f"Basic {basis}", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        diluted = _amounts(rows[i], f"Diluted {basis}", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        _amounts(rows[i + 1], f"Number of shares used in basic {share_basis} calculation", count, dollars=False)
        shares = _amounts(rows[i + 2], f"Number of shares used in diluted {share_basis} calculation", count, dollars=False)
    except _UnprovedHeadline:
        return None
    # The receipt contains only the two standalone quarter columns.
    return _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], currency, current_index=1)


def _peer_periods(groups, periods, *, amd):
    label = "Three Months Ended" if amd else "Fiscal Quarter Ended"
    totals = ({"Six Months Ended", "Nine Months Ended", "Year Ended"} if amd else
              {"Two Fiscal Quarters Ended", "Three Fiscal Quarters Ended", "Fiscal Year Ended"})
    if (groups.width != _PEER_TABLE_WIDTH or periods.width != _PEER_TABLE_WIDTH
            or set(groups.cells) != {(6, 21), (24, 33)} or groups.cells[(6, 21)] != label
            or groups.cells[(24, 33)] not in totals or set(periods.cells) != set(_PEER_PERIOD_COLUMNS)):
        raise _UnprovedHeadline("The consolidated peer statement must identify quarter and cumulative columns.")
    labels = [periods.cells[column] for column in _PEER_PERIOD_COLUMNS]
    parsed = [_FULL_DATE.fullmatch(value) for value in labels[:3]]
    if labels[3:] != [labels[0], labels[2]] or any(value is None for value in parsed):
        raise _UnprovedHeadline("The peer quarter dates cannot be bound to their columns.")
    current, sequential, year_ago = (date(int(value[3]), _MONTHS.index(value[1]) + 1, int(value[2]))
                                     for value in parsed)
    if (not 84 <= (current - sequential).days <= 105
            or any(value.weekday() != (5 if amd else 6) for value in (current, sequential, year_ago))):
        raise _UnprovedHeadline("The peer's stand-alone fiscal quarters must be in the published order.")
    return label, (current, year_ago)


def _peer_amounts(row, label, *, dollars, number_pattern=_AMOUNT, accounting=False):
    return _amounts(row, label, 5, dollars=dollars, width=_PEER_TABLE_WIDTH,
                    period_columns=_PEER_PERIOD_COLUMNS, label_end=3, number_pattern=number_pattern, accounting=accounting)


def _amd_eps_components(rows, i, ends, diluted, net, shares):
    # AMD reports continuing and discontinued amounts per share separately.
    # Their sum can differ by a cent from dividing rounded total income by shares.
    if rows[i - 8].cells.get((0, 3)) != "Net income":
        return None
    continuing_net = _peer_amounts(rows[i - 10], "Income from continuing operations, net of tax", dollars=False)
    discontinued_label = rows[i - 9].cells.get((0, 3))
    if discontinued_label not in {"Income (loss) from discontinued operations, net of tax",
                                  "(Loss) income from discontinued operations, net of tax"}:
        return None
    discontinued_net = _peer_amounts(rows[i - 9], discontinued_label, dollars=False, accounting=True)
    continuing = _peer_amounts(rows[i - 3], "Diluted earnings from continuing operations", dollars=True,
                               number_pattern=_PER_SHARE_AMOUNT)
    discontinued = _peer_amounts(rows[i - 2], "Diluted earnings from discontinued operations", dollars=True,
                                 number_pattern=_PER_SHARE_AMOUNT, accounting=True)
    for k in (0, 2):
        if (continuing_net[k] + discontinued_net[k] != net[k] or continuing[k] + discontinued[k] != diluted[k]):
            return None
    for amounts, incomes in ((continuing, continuing_net), (discontinued, discontinued_net)):
        if _confirmed_eps(ends, amounts[:3:2], incomes[:3:2], shares[:3:2], "USD", current_index=0) is None:
            return None
    return ReportedDilutedEPS(ReportedQuarterEPS(ends[0], diluted[0]), ReportedQuarterEPS(ends[1], diluted[2]), "USD")


def _peer_diluted_eps(rows, ends, *, amd):
    share_header = ("Shares used in per share calculation" if amd else
                    "Weighted-average shares used in per share calculations:")
    shares_headers = [i for i, row in enumerate(rows) if row.cells == {(0, 3): share_header}]
    income = [row for row in rows if row.cells.get((0, 3)) == "Net income"]
    if len(shares_headers) != 1 or len(income) != 1:
        return None
    i = shares_headers[0]
    if not (10 if amd else 8) <= i < len(rows) - 2:
        return None
    if amd:
        if rows[i - 7].cells != {(0, 3): "Earnings per share:"}:
            return None
        basic_label, eps_label = "Basic earnings per share", "Diluted earnings per share"
        basic_index = i - 4
    elif rows[i - 4].cells == {(0, 3): "Diluted income per share:"}:
        if rows[i - 8].cells != {(0, 3): "Basic income per share:"}:
            return None
        basic_label = eps_label = "Net income per share"
        basic_index = i - 5
    else:
        if rows[i - 3].cells != {(0, 3): "Net income per share:"}:
            return None
        basic_label, eps_label = "Basic", "Diluted"
        basic_index = i - 2
    try:
        net = _peer_amounts(income[0], "Net income", dollars=True)
        _peer_amounts(rows[basic_index], basic_label, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        diluted = _peer_amounts(rows[i - 1], eps_label, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        _peer_amounts(rows[i + 1], "Basic", dollars=False)
        shares = _peer_amounts(rows[i + 2], "Diluted", dollars=False)
        confirmed = _confirmed_eps(ends, diluted[:3:2], net[:3:2], shares[:3:2], "USD", current_index=0)
        if amd and confirmed is None:
            return _amd_eps_components(rows, i, ends, diluted, net, shares)
        return confirmed
    except _UnprovedHeadline:
        return None


def _extract_peer_table(parser, *, amd):
    units = ("(Millions except per share amounts and percentages) (Unaudited)" if amd else
             "(IN MILLIONS, EXCEPT PER SHARE DATA)")
    if parser.in_statement or parser.table_depth or parser.unit_label != units:
        raise _UnprovedHeadline("No complete peer consolidated statement with known units was verified.")
    rows = [row for row in parser.rows if row.cells]
    if len(rows) < 9 or sum(row.cells.get((0, 3)) == "Net revenue" for row in rows) != 1:
        raise _UnprovedHeadline("A unique revenue row in the consolidated peer statement is required.")
    label, ends = _peer_periods(*rows[:2], amd=amd)
    amounts = _peer_amounts(rows[2], "Net revenue", dollars=True)
    cogs = _peer_amounts(rows[5 if amd else 7], "Total cost of sales" if amd else "Total cost of revenue", dollars=False)
    gross = _peer_amounts(rows[6 if amd else 8], "Gross profit" if amd else "Gross margin", dollars=False)
    if any(revenue - cost != profit for revenue, cost, profit in zip(amounts, cogs, gross)):
        raise _UnprovedHeadline("The reported peer revenue, cost and gross profit do not reconcile.")
    current, prior = _quarter_pair(ends, amounts[:3:2], current_index=0)
    return label, current, prior, "USD", _peer_diluted_eps(rows, ends, amd=amd)


def _two_year_ends(month_day, current, prior):
    parsed = _MONTH_DAY.fullmatch(month_day)
    if parsed is None or any(not _YEAR.fullmatch(value) for value in (current, prior)):
        raise _UnprovedHeadline("The reported dates must name both year-over-year quarters.")
    month, day = _MONTHS.index(parsed[1]) + 1, int(parsed[2])
    return tuple(date(int(year), month, day) for year in (current, prior))


def _crowdstrike_eps(rows, ends, count, width):
    try:
        if (rows[25].cells != {(0, 3): "Net income (loss) per share attributable to CrowdStrike common stockholders:"}
                or rows[28].cells != {(0, 3): "Weighted-average shares used in computing net income (loss) per share attributable to CrowdStrike common stockholders:"}):
            return None
        net = _amounts(rows[24], "Net income (loss) attributable to CrowdStrike", count,
                       dollars=True, width=width, accounting=True)
        diluted = _amounts(rows[27], "Diluted", count, dollars=True, width=width, accounting=True,
                           number_pattern=_PER_SHARE_AMOUNT)
        shares = _amounts(rows[30], "Diluted", count, dollars=False, width=width)
        return _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], "USD", current_index=0)
    except _UnprovedHeadline:
        return None


def _extract_crowdstrike_table(rows):
    groups, periods = rows[:2]
    label = groups.cells.get(_QUARTER_GROUP, "")
    prefix = "Three Months Ended "
    if not label.startswith(prefix) or not set(_PERIOD_COLUMNS[:2]).issubset(periods.cells):
        raise _UnprovedHeadline("CrowdStrike's statement must identify both standalone quarters.")
    month_day = label.removeprefix(prefix)
    years = tuple(periods.cells[column] for column in _PERIOD_COLUMNS[:2])
    ends = _two_year_ends(month_day, *years)
    duration = {(4, 30): "Three Months", (7, 31): "Six Months", (10, 31): "Nine Months", (1, 31): "Year"}.get(
        (ends[0].month, ends[0].day))
    count = 2 if duration == "Three Months" and groups.width == 12 else 4
    width = 12 if count == 2 else _TABLE_WIDTH
    headings = {_QUARTER_GROUP} if count == 2 else {_QUARTER_GROUP, _TOTALS_GROUP}
    cumulative_labels = {f"{duration} Ended {month_day}"}
    if duration == "Year":
        cumulative_labels.add(f"Twelve Months Ended {month_day}")
    expected_periods = dict(zip(_PERIOD_COLUMNS[:count], years * (count // 2)))
    if (duration is None or groups.width != width or periods.width != width or periods.cells != expected_periods
            or set(groups.cells) != headings or (count == 4 and groups.cells[_TOTALS_GROUP] not in cumulative_labels)):
        raise _UnprovedHeadline("The quarter and cumulative headings do not share the same periods.")
    revenue = _amounts(rows[5], "Total revenue", count, dollars=False, width=width)
    subscriptions = _amounts(rows[3], "Subscription", count, dollars=True, width=width)
    services = _amounts(rows[4], "Professional services", count, dollars=False, width=width)
    cost = _amounts(rows[9], "Total cost of revenue", count, dollars=False, width=width)
    profit = _amounts(rows[10], "Gross profit", count, dollars=False, width=width)
    if any(total != sub + service or total != expense + gross
           for total, sub, service, expense, gross in zip(revenue, subscriptions, services, cost, profit)):
        raise _UnprovedHeadline("CrowdStrike's consolidated revenue does not reconcile.")
    return label, ends, revenue[:2], _crowdstrike_eps(rows, ends, count, width)


def _zscaler_amounts(row, label, *, dollars, accounting=False, number_pattern=_AMOUNT):
    cells = dict(row.cells)
    for start in (2, 6):
        amount, closing, joined = (start + 1, start + 2), (start + 2, start + 3), (start, start + 2)
        if accounting and cells.get(amount, "").startswith("(") and cells.get(closing) == ")":
            cells[amount] += cells.pop(closing)
        if not dollars and amount in cells and joined not in cells and (start, start + 1) not in cells:
            cells[joined] = cells.pop(amount)
    return _amounts(_Row(row.width, cells), label, 2, dollars=dollars, width=9, period_columns=((2, 4), (6, 8)),
                    label_end=1, accounting=accounting, number_pattern=number_pattern)


def _extract_zscaler_table(rows):
    quarter, month, years = rows[:3]
    if ([quarter.width, month.width, years.width] != [9, 9, 9] or quarter.cells != {(2, 8): "Three Months Ended"}
            or set(month.cells) != {(2, 8)} or set(years.cells) != {(2, 4), (6, 8)}):
        raise _UnprovedHeadline("Zscaler's table does not identify two standalone quarters.")
    ends = _two_year_ends(month.cells[(2, 8)], years.cells[(2, 4)], years.cells[(6, 8)])
    if (ends[0].month, ends[0].day) not in {(1, 31), (4, 30), (7, 31), (10, 31)}:
        raise _UnprovedHeadline("The quarter date is outside Zscaler's fiscal calendar.")
    revenue = _zscaler_amounts(rows[3], "Revenue", dollars=True)
    cost = _zscaler_amounts(rows[4], "Cost of revenue (1) (2) (3)", dollars=False)
    profit = _zscaler_amounts(rows[5], "Gross profit", dollars=False)
    if any(total != expense + gross for total, expense, gross in zip(revenue, cost, profit)):
        raise _UnprovedHeadline("Zscaler's consolidated revenue does not reconcile.")
    eps = None
    try:
        net = _zscaler_amounts(rows[17], "Net loss", dollars=True, accounting=True)
        diluted = _zscaler_amounts(rows[18], "Net loss per share, basic and diluted", dollars=True,
                                   accounting=True, number_pattern=_PER_SHARE_AMOUNT)
        shares = _zscaler_amounts(rows[19], "Weighted-average shares used in computing net loss per share, basic and diluted", dollars=False)
        eps = _confirmed_eps(ends, diluted, net, shares, "USD", current_index=0)
    except _UnprovedHeadline:
        pass
    return "Three Months Ended", ends, revenue, eps


def _extract_thousand_dollar_table(parser, *, cik):
    rows = [row for row in parser.rows if row.cells]
    if parser.in_statement or parser.table_depth or parser.unit_label != "(in thousands, except per share amounts)" or len(rows) < 31:
        raise _UnprovedHeadline("No complete consolidated statement in thousands was verified.")
    label, ends, reported, eps = _extract_crowdstrike_table(rows) if cik == _CROWDSTRIKE else _extract_zscaler_table(rows)
    current, prior = _quarter_pair(ends, tuple(value / 1_000 for value in reported), current_index=0)
    return label, current, prior, "USD", eps


def _analog_devices_diluted_eps(amounts, ends):
    try:
        diluted = amounts("Diluted earnings per common share", dollars=True, number_pattern=_PER_SHARE_AMOUNT, accounting=True)
        income = amounts("Net income", dollars=True, accounting=True)
        shares = amounts("Shares used to compute earnings per common share - diluted", dollars=False)
    except _UnprovedHeadline:
        return None
    return _confirmed_eps(ends, diluted[:2], income[:2], shares[:2], "USD", current_index=0)


def _analog_devices_quarters(parser):
    rows = [row for row in parser.rows if row.cells]
    if (parser.in_statement or parser.table_depth or parser.unit_label != "(In thousands, except per share amounts)"
            or len(rows) < 5):
        raise _UnprovedHeadline("Analog Devices must provide a complete consolidated income statement.")
    groups, periods = rows[:2]
    label = "Three Months Ended"
    if (groups.width != _TABLE_WIDTH or periods.width != _TABLE_WIDTH
            or set(groups.cells) != {_QUARTER_GROUP, _TOTALS_GROUP}
            or groups.cells[_QUARTER_GROUP] != label
            or groups.cells[_TOTALS_GROUP] not in {"Six Months Ended", "Nine Months Ended", "Twelve Months Ended"}
            or set(periods.cells) != set(_PERIOD_COLUMNS)):
        raise _UnprovedHeadline("Analog Devices must separate its quarterly and cumulative statement columns.")
    printed = [periods.cells[column] for column in _PERIOD_COLUMNS]
    months = {month[:3]: number for number, month in enumerate(_MONTHS, 1)}
    dates = [re.fullmatch(r"([A-Z][a-z]{2})\.? ([1-9][0-9]?), ([0-9]{4})", value, re.ASCII) for value in printed[:2]]
    if any(match is None or match[1] not in months for match in dates) or printed[:2] != printed[2:]:
        raise _UnprovedHeadline("The printed quarter and cumulative dates do not agree.")
    ends = tuple(date(int(match[3]), months[match[1]], int(match[2])) for match in dates)

    def amounts(label, **formatting):
        matches = [row for row in rows[2:] if row.cells.get((0, 3)) == label]
        if len(matches) != 1:
            raise _UnprovedHeadline("The reported measure does not have a unique line in the consolidated statement.")
        return _amounts(matches[0], label, 4, **formatting)

    revenue = amounts("Revenue", dollars=True)
    cost = amounts("Cost of sales", dollars=False)
    gross = amounts("Gross margin", dollars=False)
    if any(total <= 0 or total - expense != profit for total, expense, profit in zip(revenue, cost, gross)):
        raise _UnprovedHeadline("Analog Devices' reported consolidated revenue, cost and gross margin do not reconcile.")
    return label, ends, revenue, _analog_devices_diluted_eps(amounts, ends)


def analog_devices_revenue_layout(source, response, *, retrieved_at):
    """The bound exhibit and its independently reconciled quarterly and annual revenue columns."""
    html = _check_exhibit(source, response, retrieved_at)
    if source.filing.cik != _ANALOG_DEVICES:
        raise _UnprovedHeadline("The exhibit must belong to Analog Devices.")
    issuer, heading, _ = _STATEMENTS[_ANALOG_DEVICES]
    statement = _StatementParser(issuer, heading, audit_label_offset=2, ignore_hidden_padding=True)
    statement.feed(html)
    statement.close()
    visible = statement.visible_text()
    _reject_block_page(html, visible)
    _, ends, revenue, _ = _analog_devices_quarters(statement)
    return visible, tuple(end.isoformat() for end in ends), revenue


def _hpe_quarter(rows, title, *, following=_HPE_COMPANY):
    matches = [index for index in range(1, len(rows) - 4)
               if rows[index - 1:index + 3] == [_HPE_COMPANY, title, "(Unaudited)", _HPE_QUARTER]]
    if len(matches) != 1:
        raise _UnprovedHeadline("The original HPE exhibit must uniquely establish the quarter.")
    start = matches[0]
    limit = next((index for index in range(start + 5, min(start + 90, len(rows))) if rows[index] == following), None)
    if limit is None or rows[start + 4] != _HPE_UNITS:
        raise _UnprovedHeadline("The HPE quarter must identify its printed units and table extent.")
    dates = rows[start + 3]
    printed = re.findall(r"[A-Za-z]+ [0-9]{1,2}, [0-9]{4}", dates)
    parsed = [_FULL_DATE.fullmatch(value) for value in printed]
    if len(parsed) != 3 or " ".join(printed) != dates or any(value is None for value in parsed):
        raise _UnprovedHeadline("Three separately printed HPE quarter ends are required.")
    ends = tuple(date(int(value[3]), _MONTHS.index(value[1]) + 1, int(value[2])) for value in parsed)
    if not ends[0] > ends[1] > ends[2] or not 80 <= (ends[0] - ends[1]).days <= 102:
        raise _UnprovedHeadline("The sequential and year-ago quarters were not established.")
    return ends, rows[start + 5:limit]


def _hpe_values(rows, label, *, dollars=False, number_pattern=_AMOUNT, accounting=False):
    prefix = label + " "
    matches = [row.removeprefix(prefix) for row in rows if row.startswith(prefix)]
    if len(matches) != 1:
        raise _UnprovedHeadline("The HPE figure must identify exactly one reported line.")
    cells = matches[0].split(" ")
    if (dollars and (len(cells) != 6 or cells[::2] != ["$"] * 3)) or (not dollars and len(cells) != 3):
        raise _UnprovedHeadline("HPE's reported values must occupy the three separate columns.")
    values = []
    for value in cells[1::2] if dollars else cells:
        if accounting and value == "—":
            values.append(Decimal(0))
            continue
        negative = accounting and value.startswith("(") and value.endswith(")")
        digits = value[1:-1] if negative else value
        if not number_pattern.fullmatch(digits):
            raise _UnprovedHeadline("HPE's printed value has an unexpected number format.")
        number = Decimal(digits.replace(",", ""))
        values.append(-number if negative else number)
    return tuple(values)


def _hpe_metric_section(rows, label, *, width):
    if rows.count(label) != 1:
        raise _UnprovedHeadline("The original HPE earnings measure heading is not unique.")
    start = rows.index(label) + 1
    return rows[start:start + width]


def _hpe_reported_eps(all_rows, ends, income_statement):
    try:
        verified_ends, note = _hpe_quarter(all_rows, "Calculation of Diluted Net Earnings Per Share", following="Non-GAAP Net EPS")
        if verified_ends != ends:
            return None
        common = _hpe_values(income_statement, "Net earnings attributable to common stockholders", dollars=True, accounting=True)
        statement_eps = _hpe_values(_hpe_metric_section(income_statement, "Net Earnings Per Share Attributable to Common Stockholders:", width=2),
                                    "Diluted", number_pattern=_PER_SHARE_AMOUNT, accounting=True)
        shares = _hpe_values(_hpe_metric_section(income_statement, "Weighted-average Shares Used to Compute Net Earnings Per Share:", width=2), "Diluted")
        note_common = _hpe_values(note, "GAAP net earnings attributable to common stockholders - Basic", dollars=True, accounting=True)
        pre_adjustment = _hpe_values(note[:4], "Plus: 7.625% Series C mandatory convertible preferred stock dividends", accounting=True)
        diluted_income = _hpe_values(note, "GAAP net earnings attributable to HPE - Diluted", dollars=True, accounting=True)
        note_shares = _hpe_values(note, "Weighted-average shares used to compute diluted net EPS")
        note_eps = _hpe_values(_hpe_metric_section(note, "GAAP Net EPS", width=2), "Diluted", dollars=True,
                              number_pattern=_PER_SHARE_AMOUNT, accounting=True)
        if (common != note_common or statement_eps != note_eps or shares != note_shares
                or tuple(base + dividends for base, dividends in zip(note_common, pre_adjustment)) != diluted_income):
            return None
        return _confirmed_eps(ends[::2], note_eps[::2], diluted_income[::2], shares[::2], "USD", current_index=0)
    except _UnprovedHeadline:
        return None


def _hpe_headline(visible):
    all_rows = [" ".join(line.split()) for line in visible.splitlines() if line.strip()]
    ends, income_statement = _hpe_quarter(all_rows, _HPE_HEADING)
    reported = _hpe_values(income_statement[:1], "Net revenue", dollars=True)
    costs = _hpe_values(income_statement, "Total costs and expenses")
    labels = ("Earnings from operations", "Earnings (loss) from operations")
    operating_rows = [(label, row) for row in income_statement for label in labels if row.startswith(label + " ")]
    if len(operating_rows) != 1:
        raise _UnprovedHeadline("The quarterly HPE operating earnings line is ambiguous.")
    label, row = operating_rows[0]
    operating = _hpe_values([row], label, accounting=True)
    if any(revenue <= 0 or revenue - cost != earnings for revenue, cost, earnings in zip(reported, costs, operating)):
        raise _UnprovedHeadline("HPE's printed consolidated revenue did not reconcile.")
    current, prior = _quarter_pair(ends[::2], reported[::2], current_index=0)
    return _HPE_QUARTER, current, prior, "USD", _hpe_reported_eps(all_rows, ends, income_statement)


def _dell_row(rows, label, *, periods, dollars=False, pattern=_AMOUNT, signed=False):
    matched = [row[1:] for row in rows if row and row[0] == label]
    width = 5 if dollars else 3
    if len(matched) != 1 or len(matched[0]) != periods * width:
        raise _UnprovedHeadline("Dell's exact statement row does not match the printed periods.")
    grid = matched[0]
    values = []
    for offset in range(0, len(grid), width):
        group = grid[offset:offset + width]
        if not re.fullmatch(r"(?:[0-9,]+|\([0-9,]+\)|[—–-])%", group[-1]):
            raise _UnprovedHeadline("A Dell comparison column is missing its percentage.")
        if dollars and (group[0] != "$" or group[2] != "$"):
            raise _UnprovedHeadline("Dell's original amount lacks its printed currency.")
        for text in (group[1:4:2] if dollars else group[:2]):
            negative = signed and text.startswith("(") and text.endswith(")")
            digits = text[1:-1] if negative else text
            if not pattern.fullmatch(digits):
                raise _UnprovedHeadline("A Dell statement value has an unexpected number format.")
            value = Decimal(digits.replace(",", ""))
            values.append(-value if negative else value)
    return tuple(values[:2])


def _dell_headline(visible):
    lines = visible.splitlines()
    start = [index for index in range(len(lines) - 3)
             if lines[index:index + 3] == [_DELL_COMPANY, _DELL_HEADING, _DELL_UNITS]]
    if len(start) != 1:
        raise _UnprovedHeadline("One original Dell income statement with its printed units is required.")
    rows = [tuple(cell.strip() for cell in row.split("\t") if cell.strip()) for row in lines[start[0] + 3:]]
    first = next((index for index, row in enumerate(rows) if row), None)
    groups = rows[first] if first is not None else ()
    if groups not in {(_DELL_PERIOD,), (_DELL_PERIOD, "Six Months Ended"),
                      (_DELL_PERIOD, "Nine Months Ended"), (_DELL_PERIOD, "Fiscal Year Ended")}:
        raise _UnprovedHeadline("Dell's reported periods are ambiguous.")
    dates = next((row for row in rows[(first + 1):] if row), ())
    if len(dates) != len(groups) * 3 or any(dates[i] != "Change" for i in range(2, len(dates), 3)):
        raise _UnprovedHeadline("Dell's current and prior quarter ends must be in named columns.")
    matches = [_FULL_DATE.fullmatch(value) for value in dates[:2]]
    if not all(matches):
        raise _UnprovedHeadline("Dell's two original quarter ends must be printed as dates.")
    ends = tuple(date(int(match[3]), _MONTHS.index(match[1]) + 1, int(match[2])) for match in matches)
    try:
        first = rows.index(("Net revenue:",))
        cost = rows.index(("Cost of net revenue:",), first + 1)
        expenses = rows.index(("Operating expenses:",), cost + 1)
        eps = rows.index(("Earnings per share:",), expenses + 1)
        shares = rows.index(("Weighted average shares:",), eps + 1)
        margins = rows.index(("Percentage of Total Net Revenue:",), shares + 1)
    except ValueError:
        raise _UnprovedHeadline("Statements and per-share metrics must appear in their original sections.") from None
    periods = len(groups)
    product = _dell_row(rows[first:cost], "Products", periods=periods, dollars=True)
    service = _dell_row(rows[first:cost], "Services", periods=periods)
    revenue = _dell_row(rows[first:cost], "Total net revenue", periods=periods)
    gross = _dell_row(rows[cost:expenses], "Gross margin", periods=periods, signed=True)
    cost_labels = [row[0] for row in rows[cost:expenses] if row and row[0] in {"Total cost of revenue", "Total cost of net revenue"}]
    if len(cost_labels) != 1:
        raise _UnprovedHeadline("Dell's total cost of revenue must appear once in the original statement.")
    cost_total = _dell_row(rows[cost:expenses], cost_labels[0], periods=periods)
    if any(p + s != r or r - c != g for p, s, r, c, g in zip(product, service, revenue, cost_total, gross, strict=True)):
        raise _UnprovedHeadline("Dell's published revenue detail and gross margin did not reconcile.")
    current, prior = _quarter_pair(ends, revenue, current_index=0)
    net = _dell_row(rows[expenses:eps], "Net income", periods=periods, dollars=True, signed=True)
    diluted = _dell_row(rows[eps:shares], "Diluted", periods=periods, dollars=True, pattern=_PER_SHARE_AMOUNT, signed=True)
    counts = _dell_row(rows[shares:margins], "Diluted", periods=periods)
    return _DELL_PERIOD, current, prior, "USD", _confirmed_eps(ends, diluted, net, counts, "USD", current_index=0)


def _printed_statement_amounts(rows, label, count, *, dollars=False, pattern=_AMOUNT, signed=False, dash_is_zero=False):
    matches = [row[1:] for row in rows if row[0] == label]
    if len(matches) != 1:
        raise _UnprovedHeadline("The original statement must contain one matching line.")
    cells = matches[0]
    if dollars and (len(cells) != 2 * count or cells[::2] != ("$",) * count):
        raise _UnprovedHeadline("The original amount lacks its printed currency.")
    values = cells[1::2] if dollars else cells
    if len(values) != count:
        raise _UnprovedHeadline("The reported values must match the original statement columns.")
    parsed = []
    for value in values:
        if dash_is_zero and value == "—":
            parsed.append(Decimal(0))
            continue
        negative = signed and value.startswith("(") and value.endswith(")")
        digits = value[1:-1] if negative else value
        if not pattern.fullmatch(digits):
            raise _UnprovedHeadline("The reported values must match the original statement columns.")
        number = Decimal(digits.replace(",", ""))
        parsed.append(-number if negative else number)
    return tuple(parsed)


def _zscaler_historical_headline(visible):
    rows = [tuple(field.strip() for field in line.split("\t") if field.strip()) for line in visible.splitlines()]
    rows = [row for row in rows if row]
    issuer, heading, _ = _STATEMENTS[_ZSCALER]
    signature = [(issuer,), (heading,), ("(in thousands, except per share amounts)",), ("(unaudited)",)]
    starts = [index + len(signature) for index in range(len(rows)) if rows[index:index + len(signature)] == signature]
    if len(starts) != 1:
        raise _UnprovedHeadline("One original Zscaler operations statement is required.")
    start = starts[0]
    try:
        groups, months, years = rows[start:start + 3]
        statement = rows[start + 3:rows.index((issuer,), start + 3)]
    except ValueError:
        raise _UnprovedHeadline("Zscaler's original comparative statement is incomplete.") from None
    periods = {"January 31,": "Six Months Ended", "April 30,": "Nine Months Ended", "July 31,": "Year Ended"}
    quarter = "Three Months Ended"
    if (len(months) != 2 or months[0] != months[1] or months[0] not in periods
            or groups != (quarter, periods[months[0]]) or len(years) != 4 or years[:2] != years[2:]):
        raise _UnprovedHeadline("Zscaler must distinguish quarterly from cumulative figures.")
    ends = _two_year_ends(months[0], *years[:2])
    revenue = _printed_statement_amounts(statement, "Revenue", 4, dollars=True)
    cost_label = "Cost of revenue (1) (2) (3)"
    if len(statement) < 4 or statement[1] != (cost_label,) or statement[3][0] != "Gross profit":
        raise _UnprovedHeadline("The original Zscaler cost and profit lines are required.")
    cost = _printed_statement_amounts([statement[1] + statement[2]], cost_label, 4)
    gross = _printed_statement_amounts(statement, "Gross profit", 4)
    if any(total <= 0 or total - expense != profit for total, expense, profit in zip(revenue, cost, gross, strict=True)):
        raise _UnprovedHeadline("Zscaler's original revenue and cost did not reconcile to gross profit.")
    current, prior = _quarter_pair(ends, tuple(amount / 1_000 for amount in revenue[:2]), current_index=0)
    eps = None
    try:
        net = _printed_statement_amounts(statement, "Net loss", 4, dollars=True, signed=True)
        diluted = _printed_statement_amounts(statement, "Net loss per share, basic and diluted", 4, dollars=True,
                                             pattern=_PER_SHARE_AMOUNT, signed=True)
        shares = _printed_statement_amounts(statement, "Weighted-average shares used in computing net loss per share, basic and diluted", 4)
        eps = _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], "USD", current_index=0)
    except _UnprovedHeadline:
        pass
    return quarter, current, prior, "USD", eps


def _lam_research_headline(visible):
    rows = [tuple(field.strip() for field in line.split("\t") if field.strip()) for line in visible.splitlines()]
    rows = [row for row in rows if row]
    starts = [index for index in range(len(rows) - 4)
              if rows[index:index + 3] == [(_LAM_COMPANY,), (_LAM_HEADING,), (_LAM_UNITS,)]]
    if len(starts) != 1:
        raise _UnprovedHeadline("The original Lam Research income statement and its units are required.")
    start = starts[0] + 3
    try:
        original = rows[start:rows.index((_LAM_COMPANY,), start)]
        group = original.index(next(row for row in original if row[0] == _LAM_PERIOD))
        eps_start = original.index(("Net income per share:",))
    except (StopIteration, ValueError):
        raise _UnprovedHeadline("The original Lam Research quarter and share figures are required.") from None
    heading = original[group]
    if heading not in {(_LAM_PERIOD,), (_LAM_PERIOD, "Six Months Ended"),
                       (_LAM_PERIOD, "Nine Months Ended"), (_LAM_PERIOD, "Twelve Months Ended")}:
        raise _UnprovedHeadline("Lam Research must name the original quarterly columns.")
    count = 3 if len(heading) == 1 else 5
    first_revenue = next((i for i, row in enumerate(original) if row[0] == "Revenue"), -1)
    if not group < first_revenue < eps_start:
        raise _UnprovedHeadline("The original Lam Research statements have shifted.")
    printed = " ".join(cell for row in original[group + 1:first_revenue] for cell in row)
    printed = re.sub(r"\s*\((?:unaudited|1)\)", "", printed)
    date_pattern = _MONTH + r" ([1-9][0-9]?), ([0-9]{4})"
    if not re.fullmatch(rf"{date_pattern}(?: {date_pattern}){{{count - 1}}}", printed):
        raise _UnprovedHeadline("Each Lam Research statement column must have a complete original date.")
    dates = tuple(date(int(year), _MONTHS.index(month) + 1, int(day))
                  for month, day, year in re.findall(date_pattern, printed))
    if not 75 <= (dates[0] - dates[1]).days <= 105 or (count == 5 and dates[3:] != (dates[0], dates[2])):
        raise _UnprovedHeadline("The Lam Research statement must separate quarter and cumulative dates.")
    indices = (0, 2)
    ends = tuple(dates[index] for index in indices)

    operations = original[first_revenue:eps_start]
    revenue = _printed_statement_amounts(operations, "Revenue", count, dollars=True)
    cost = _printed_statement_amounts(operations, "Cost of goods sold", count)
    restructuring_label = "Restructuring charges, net - cost of goods sold"
    total_cost_label = "Total cost of goods sold"
    if any(row[0] in (restructuring_label, total_cost_label) for row in operations):
        restructuring = _printed_statement_amounts(operations, restructuring_label, count, signed=True, dash_is_zero=True)
        total_cost = _printed_statement_amounts(operations, total_cost_label, count)
        if any(base + adjustment != total for base, adjustment, total in zip(cost, restructuring, total_cost, strict=True)):
            raise _UnprovedHeadline("Lam Research's reported restructuring must reconcile to total cost of goods sold.")
        cost = total_cost
    gross = _printed_statement_amounts(operations, "Gross margin", count)
    if any(total <= 0 or total - expense != profit for total, expense, profit in zip(revenue, cost, gross, strict=True)):
        raise _UnprovedHeadline("Lam Research's original consolidated gross margin does not reconcile.")
    current, prior = _quarter_pair(ends, tuple(revenue[index] / 1_000 for index in indices), current_index=0)
    net = _printed_statement_amounts(operations, "Net income", count, dollars=True)
    per_share = original[eps_start:]
    pre_split, post_split = ("Pre-split:",), ("Post-split:",)
    if pre_split in original or post_split in original:
        if (original.count(pre_split) != 1 or original.count(post_split) != 1
                or not original.index(pre_split) < eps_start < original.index(post_split)):
            raise _UnprovedHeadline("The original Lam Research per-share table must identify both share bases.")
        per_share = original[original.index(post_split) + 1:]
    eps_heading, shares_heading = ("Net income per share:",), ("Number of shares used in per share calculations:",)
    if (not per_share or per_share[0] != eps_heading or per_share.count(eps_heading) != 1
            or per_share.count(shares_heading) != 1):
        raise _UnprovedHeadline("The original Lam Research earnings and share counts must use one identified basis.")
    shares_start = per_share.index(shares_heading)
    eps = _printed_statement_amounts(per_share[:shares_start], "Diluted", count, dollars=True, pattern=_PER_SHARE_AMOUNT)
    diluted = _printed_statement_amounts(per_share[shares_start:], "Diluted", count)
    verified_eps = _confirmed_eps(ends, tuple(eps[i] for i in indices), tuple(net[i] for i in indices),
                                  tuple(diluted[i] for i in indices), "USD", current_index=0)
    return _LAM_PERIOD, current, prior, "USD", verified_eps


def _applied_materials_headline(visible):
    rows = [tuple(cell.strip() for cell in line.split("\t") if cell.strip()) for line in visible.splitlines()]
    rows = [row for row in rows if row]
    starts = [index for index in range(len(rows) - 4)
              if rows[index:index + 2] == [(_APPLIED_COMPANY,), (_APPLIED_HEADING,)]]
    if len(starts) != 1:
        raise _UnprovedHeadline("One original Applied Materials consolidated income statement is required.")
    start = starts[0] + 2
    groups = rows[start]
    quarter = "Three Months Ended"
    if groups not in {(quarter,), (quarter, "Six Months Ended"), (quarter, "Nine Months Ended"), (quarter, "Twelve Months Ended")}:
        raise _UnprovedHeadline("Applied Materials' fiscal groups must distinguish quarters from cumulative figures.")
    count = 2 * len(groups)
    try:
        first_revenue = next(i for i in range(start + 1, min(start + 9, len(rows))) if rows[i][0] == "Revenue")
        if rows[start + 1][0] != _APPLIED_UNITS:
            raise ValueError()
        end = rows.index((_APPLIED_COMPANY,), first_revenue)
        eps_start = rows.index(("Earnings per share:",), first_revenue, end)
        shares_start = rows.index(("Weighted average number of shares:",), eps_start + 1, end)
    except (StopIteration, ValueError):
        raise _UnprovedHeadline("Applied Materials' original units and per-share statements are required.") from None
    printed = " ".join(field for row in rows[start + 1:first_revenue] for field in row)
    printed = printed.removeprefix(_APPLIED_UNITS + " ")
    date_pattern = _MONTH + r" ([1-9][0-9]?), ([0-9]{4})"
    if not re.fullmatch(rf"{date_pattern}(?: {date_pattern}){{{count - 1}}}", printed):
        raise _UnprovedHeadline("The original Applied Materials statement must print all period ends.")
    dates = tuple(date(int(year), _MONTHS.index(month) + 1, int(day))
                  for month, day, year in re.findall(date_pattern, printed))
    if count == 4 and dates[:2] != dates[2:]:
        raise _UnprovedHeadline("The comparative and cumulative period ends do not agree.")
    operations = rows[first_revenue:eps_start]
    revenue = _printed_statement_amounts(operations, "Revenue", count, dollars=True)
    cost = _printed_statement_amounts(operations, "Cost of products sold", count)
    gross = _printed_statement_amounts(operations, "Gross profit", count)
    if any(total <= 0 or total - expense != profit for total, expense, profit in zip(revenue, cost, gross, strict=True)):
        raise _UnprovedHeadline("Applied Materials' original gross profit does not reconcile to revenue and cost.")
    ends = dates[:2]
    current, prior = _quarter_pair(ends, revenue[:2], current_index=0)
    net = _printed_statement_amounts(operations, "Net income", count, dollars=True)
    eps = _printed_statement_amounts(rows[eps_start:shares_start], "Diluted", count, dollars=True, pattern=_PER_SHARE_AMOUNT)
    shares = _printed_statement_amounts(rows[shares_start:end], "Diluted", count)
    return quarter, current, prior, "USD", _confirmed_eps(ends, eps[:2], net[:2], shares[:2], "USD", current_index=0)


def _astera_labs_headline(visible):
    rows = [tuple(field.strip() for field in line.split("\t") if field.strip()) for line in visible.splitlines()]
    rows = [row for row in rows if row]
    signature = [(_ASTERA_COMPANY,), (_ASTERA_HEADING,), (_ASTERA_UNITS,)]
    starts = [index for index in range(len(rows) - 3) if rows[index:index + 3] == signature]
    if len(starts) != 1:
        raise _UnprovedHeadline("One original Astera Labs consolidated income statement is required.")
    start = starts[0] + 3
    quarter = "Three Months Ended"
    groups = rows[start]
    if groups not in {(quarter,), (quarter, "Six Months Ended"), (quarter, "Nine Months Ended"), (quarter, "Years Ended")}:
        raise _UnprovedHeadline("Astera Labs must distinguish three quarters from any cumulative amounts.")
    count = 3 if len(groups) == 1 else 5
    try:
        first_revenue = next(i for i in range(start + 1, min(start + 9, len(rows))) if rows[i][0] == "Revenue")
        end = rows.index((_ASTERA_COMPANY,), first_revenue)
        eps_start = next(i for i in range(first_revenue, end) if rows[i] in {
            ("Net income per share:",), ("Net income per share attributable to common stockholders:",),
            ("Net income (loss) per share attributable to common stockholders:",),
        })
        eps_title = rows[eps_start][0]
        shares_title = "Weighted-average shares used in calculating " + eps_title.replace("Net income", "net income", 1)
        shares_start = rows.index((shares_title,), eps_start + 1, end)
    except (StopIteration, ValueError):
        raise _UnprovedHeadline("The original income and per-share statement rows are required.") from None
    printed = " ".join(field for row in rows[start + 1:first_revenue] for field in row)
    date_pattern = _MONTH + r" ([1-9][0-9]?), ([0-9]{4})"
    if not re.fullmatch(rf"{date_pattern}(?: {date_pattern}){{{count - 1}}}", printed):
        raise _UnprovedHeadline("The original Astera Labs statement must print each period end.")
    dates = tuple(date(int(year), _MONTHS.index(month) + 1, int(day))
                  for month, day, year in re.findall(date_pattern, printed))
    indices = (0, 2)
    ends = tuple(dates[i] for i in indices)
    if not 75 <= (dates[0] - dates[1]).days <= 105 or (count == 5 and ends != dates[3:]):
        raise _UnprovedHeadline("Astera Labs' sequential and comparable quarters must match the printed periods.")
    operations = rows[first_revenue:eps_start]
    revenue = _printed_statement_amounts(operations, "Revenue", count, dollars=True)
    cost = _printed_statement_amounts(operations, "Cost of revenue", count)
    gross = _printed_statement_amounts(operations, "Gross profit", count)
    if any(total <= 0 or total - expense != profit for total, expense, profit in zip(revenue, cost, gross, strict=True)):
        raise _UnprovedHeadline("Astera Labs' original gross profit does not reconcile.")
    current, prior = _quarter_pair(ends, tuple(revenue[i] / 1_000 for i in indices), current_index=0)
    net_label = "Net income (loss)" if "(loss)" in rows[eps_start][0] else "Net income"
    net = _printed_statement_amounts(operations, net_label, count, dollars=True, signed=True)
    eps = _printed_statement_amounts(rows[eps_start:shares_start], "Diluted", count, dollars=True,
                                     pattern=_PER_SHARE_AMOUNT, signed=True)
    shares = _printed_statement_amounts(rows[shares_start:end], "Diluted", count)
    diluted = _confirmed_eps(ends, tuple(eps[i] for i in indices), tuple(net[i] for i in indices),
                             tuple(shares[i] for i in indices), "USD", current_index=0)
    return quarter, current, prior, "USD", diluted


def _calendar_peer_headline(visible, *, arista):
    rows = [tuple(cell.strip() for cell in line.split("\t") if cell.strip()) for line in visible.splitlines()]
    rows = [row for row in rows if row]
    if arista:
        company = _ARISTA_COMPANY
        titles = ("Condensed Consolidated Income Statements", "Condensed Consolidated Statements of Income")
        units = (_ARISTA_UNITS,)
    else:
        company = _CELESTICA_COMPANY
        titles = (_CELESTICA_HEADING,)
        units = (_CELESTICA_UNITS, "(unaudited)")
    prefixes = {((company,), (title,), *((unit,) for unit in units)) for title in titles}
    length = 2 + len(units)
    starts = [index + length for index in range(len(rows)) if tuple(rows[index:index + length]) in prefixes]
    if len(starts) != 1:
        raise _UnprovedHeadline("A unique original consolidated income statement is required.")
    start = starts[0]
    try:
        statement = rows[start:rows.index((company,), start)]
        revenue_label = "Total revenue" if arista else "Revenue"
        revenue_start = next(i for i, row in enumerate(statement) if row[0] == revenue_label)
    except (StopIteration, ValueError):
        raise _UnprovedHeadline("The original statement and its revenue figures are required.") from None

    periods = {
        "March 31": (3, 31, None), "June 30": (6, 30, "Six"),
        "September 30": (9, 30, "Nine"), "December 31": (12, 31, "Twelve"),
    }
    for end, (month, day, cumulative) in periods.items():
        if arista:
            labels = (f"Three Months Ended {end},",) + ((f"{cumulative} Months Ended {end},",) if cumulative else ())
            header = [labels]
        else:
            other = {None: (), "Six": ("Six months ended",), "Nine": ("Nine months ended",), "Twelve": ("Year ended",)}[cumulative]
            labels = ("Three months ended",) + other
            header = [labels, (end,) * len(labels)]
        if statement[:len(header)] == header:
            break
    else:
        raise _UnprovedHeadline("The statement must identify its quarterly and cumulative columns.")
    names = statement[len(header)] if len(statement) > len(header) else ()
    count = len(labels) * 2
    if (len(names) != count or not all(_YEAR.fullmatch(value) for value in names)
            or int(names[0]) != int(names[1]) + 1 or names != names[:2] * len(labels)):
        raise _UnprovedHeadline("The statement must separate the quarter from the cumulative periods.")
    ends = tuple(date(int(year), month, day) for year in names[:2])

    cost_label = "Total cost of revenue" if arista else "Cost of sales"
    gross_label = "Total gross profit" if arista and month == 12 else "Gross profit"
    net_label = "Net income" if arista else "Net earnings"
    eps_label = "Net income per share:" if arista and month != 12 else "Earnings per share:"
    shares_label = ("Weighted-average common shares outstanding:" if month == 12
                    else "Weighted-average shares used in computing net income per share:") if arista else (
                        "Weighted-average shares used in computing per share amounts (in millions):")
    try:
        eps_section = statement.index((eps_label,))
        shares_section = statement.index((shares_label,))
    except ValueError:
        raise _UnprovedHeadline("The original per-share figures must be present.") from None
    if not len(header) < revenue_start < eps_section < shares_section:
        raise _UnprovedHeadline("The original statement rows are not in their expected sections.")

    operating = statement[revenue_start:eps_section]
    amounts = _printed_statement_amounts(operating, revenue_label, count, dollars=not arista, pattern=_TENTH_OF_A_MILLION)
    costs = _printed_statement_amounts(operating, cost_label, count, pattern=_TENTH_OF_A_MILLION)
    gross = _printed_statement_amounts(operating, gross_label, count, pattern=_TENTH_OF_A_MILLION, signed=True)
    if any(total <= 0 or total - expense != profit for total, expense, profit in zip(amounts, costs, gross, strict=True)):
        raise _UnprovedHeadline("The original consolidated revenue and cost must reconcile to gross profit.")
    net = _printed_statement_amounts(operating, net_label, count, dollars=True, pattern=_TENTH_OF_A_MILLION, signed=True)
    eps = _printed_statement_amounts(statement[eps_section:shares_section], "Diluted", count, dollars=True,
                                     pattern=_PER_SHARE_AMOUNT, signed=True)
    shares = _printed_statement_amounts(statement[shares_section:], "Diluted", count, pattern=_TENTH_OF_A_MILLION)
    current, prior = _quarter_pair(ends, amounts[:2], current_index=0)
    diluted = _confirmed_eps(ends, eps[:2], net[:2], shares[:2], "USD", current_index=0)
    return f"Three months ended {end}", current, prior, "USD", diluted


def _software_headline(visible, cik):
    rows = [tuple(cell.strip() for cell in row.split("\t") if cell.strip()) for row in visible.splitlines()]
    rows = [row for row in rows if row]
    issuer, heading, metric = _STATEMENTS[cik]
    signature = [(issuer,), (heading,), (_SOFTWARE_UNITS[cik],)]
    if cik == _WORKDAY:
        signature.append(("(unaudited)",))
    starts = [i + len(signature) for i in range(len(rows)) if rows[i:i + len(signature)] == signature]
    if len(starts) != 1:
        raise _UnprovedHeadline("One consolidated statement with its original units is required.")
    start = starts[0]
    try:
        statement = rows[start:rows.index((issuer,), start)]
        groups, years = statement[:2]
        revenue_header = statement.index(("Revenues:" if cik == _WORKDAY else "Net revenue:",))
        (revenue_end,) = (i for i, row in enumerate(statement) if row[0] == metric)
    except ValueError:
        raise _UnprovedHeadline("The original period columns and consolidated revenue are required.") from None

    periods = {"April 30,": None, "July 31,": "Six Months Ended", "October 31,": "Nine Months Ended", "January 31,": "Fiscal Year Ended"}
    for month_end, cumulative in periods.items():
        labels = (f"Three Months Ended {month_end}",)
        if cumulative:
            labels += (f"{cumulative} {month_end}",)
        if groups == labels:
            break
    else:
        raise _UnprovedHeadline("The quarterly columns must be separate from cumulative totals.")
    count = len(groups) * 2
    if len(years) != count or (count == 4 and years[:2] != years[2:]) or revenue_end <= revenue_header:
        raise _UnprovedHeadline("The original columns must identify matching quarterly dates.")
    ends = _two_year_ends(month_end, *years[:2])
    revenue_rows = statement[revenue_header + 1:revenue_end + 1]
    revenue = _printed_statement_amounts(revenue_rows, metric, count)
    if cik == _WORKDAY:
        subscription = _printed_statement_amounts(revenue_rows, "Subscription services", count, dollars=True)
        other = _printed_statement_amounts(revenue_rows, "Professional services", count)
        eps_label = "Net income per share, diluted"
        share_label = "Weighted-average shares used to compute net income per share, diluted"
    else:
        legacy_maintenance = any(row[0] == "Maintenance" for row in revenue_rows)
        subscription_label = "Total subscription and maintenance revenue" if legacy_maintenance else "Subscription (1)"
        subscription = _printed_statement_amounts(revenue_rows, subscription_label, count, dollars=not legacy_maintenance)
        other = _printed_statement_amounts(revenue_rows, "Other", count)
        eps_label = "Diluted net income per share"
        share_label = "Weighted average shares used in computing diluted net income per share"
    if any(sub + remaining != total for sub, remaining, total in zip(subscription, other, revenue, strict=True)):
        raise _UnprovedHeadline("The reported revenue components did not reconcile.")
    current, prior = _quarter_pair(ends, revenue[:2], current_index=0)

    # The earnings exhibits stop at dollar signs, so their currency stays unset.
    eps = None
    try:
        net = _printed_statement_amounts(statement, "Net income", count, dollars=True, signed=True)
        diluted = _printed_statement_amounts(statement, eps_label, count, dollars=True, pattern=_PER_SHARE_AMOUNT, signed=True)
        shares = _printed_statement_amounts(statement, share_label, count)
        eps = _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], None, current_index=0,
                             shares_per_million=1000 if cik == _WORKDAY else 1)
    except _UnprovedHeadline:
        pass  # Revenue is still supported if the printed per-share evidence is incomplete.
    return f"Three months ended {month_end.rstrip(',')}", current, prior, None, eps


def _palantir_headline(visible):
    rows = [tuple(cell.strip() for cell in row.split("\t") if cell.strip()) for row in visible.splitlines()]
    rows = [row for row in rows if row]
    issuer, heading, metric = _STATEMENTS[_PALANTIR]
    signature = [(issuer,), (heading,), (_PALANTIR_UNITS,), ("(unaudited)",)]
    starts = [i + len(signature) for i in range(len(rows)) if rows[i:i + len(signature)] == signature]
    if len(starts) != 1:
        raise _UnprovedHeadline("One original Palantir operations statement is required.")
    start = starts[0]
    try:
        statement = rows[start:rows.index((issuer,), start)]
    except ValueError:
        raise _UnprovedHeadline("Palantir's original operations statement is incomplete.") from None

    for month, cumulative in (("March 31,", None), ("June 30,", "Six Months Ended"),
                              ("September 30,", "Nine Months Ended"), ("December 31,", "Years Ended")):
        header = [(f"Three Months Ended {month}",) + ((f"{cumulative} {month}",) if cumulative else ())]
        split_header = [("Three Months Ended",), (month, cumulative), (month,)] if cumulative else []
        if statement[:1] == header:
            header_rows = 1
            break
        if split_header and statement[:3] == split_header:
            header_rows = 3
            break
    else:
        raise _UnprovedHeadline("Palantir's original quarter and any cumulative columns are required.")
    years = statement[header_rows] if len(statement) > header_rows else ()
    count = 4 if cumulative else 2
    if len(years) != count or (count == 4 and years[:2] != years[2:]):
        raise _UnprovedHeadline("Palantir's quarterly years must match the original columns.")
    ends = _two_year_ends(month, *years[:2])

    cost_label = "Cost of revenue (1)"
    net_label = "Net income attributable to common stockholders"
    eps_label = "Earnings per share attributable to common stockholders, diluted"
    shares_label = "Weighted-average shares of common stock outstanding used in computing earnings per share attributable to common stockholders, diluted"
    detail = statement[header_rows + 1:]
    # Some release cells wrap the amounts to their own text line. Bind that line only to its immediately preceding label.
    names = {cost_label, net_label, eps_label, shares_label}
    amounts = [row + detail[i + 1] if len(row) == 1 and row[0] in names and i + 1 < len(detail) else row
               for i, row in enumerate(detail)]
    revenue = _printed_statement_amounts(amounts, metric, count, dollars=True)
    cost = _printed_statement_amounts(amounts, cost_label, count)
    gross = _printed_statement_amounts(amounts, "Gross profit", count)
    if any(total - expense != profit for total, expense, profit in zip(revenue, cost, gross, strict=True)):
        raise _UnprovedHeadline("Palantir's consolidated revenue and cost do not reconcile to gross profit.")
    current, prior = _quarter_pair(ends, tuple(value / 1000 for value in revenue[:2]), current_index=0)

    # The exhibit uses dollar symbols only. Income and weighted-average shares both use thousands.
    eps = None
    try:
        net = _printed_statement_amounts(amounts, net_label, count, dollars=True, signed=True)
        diluted = _printed_statement_amounts(amounts, eps_label, count, dollars=True, pattern=_PER_SHARE_AMOUNT, signed=True)
        shares = _printed_statement_amounts(amounts, shares_label, count)
        eps = _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], None, current_index=0)
    except _UnprovedHeadline:
        pass  # The original revenue and margin can still be read when EPS is unproved.
    return f"Three months ended {month.rstrip(',')}", current, prior, None, eps


def _rocket_lab_headline(visible):
    rows = [tuple(cell.strip() for cell in line.split("\t") if cell.strip()) for line in visible.splitlines()]
    rows = [row for row in rows if row]
    signature = [(_ROCKET_LAB_COMPANY,), (_ROCKET_LAB_STATEMENT,)]
    starts = [i + 2 for i in range(len(rows) - 4) if rows[i:i + 2] == signature and rows[i + 3] == (_ROCKET_LAB_UNITS,)]
    if len(starts) != 1:
        raise _UnprovedHeadline("One original Rocket Lab statement with verified units is required.")
    start = starts[0]
    try:
        statement = rows[start:rows.index((_ROCKET_LAB_COMPANY,), start)]
        title, _, groups, years = statement[:4]
        revenue_start = statement.index(("Revenues:",))
        cost_start = statement.index(("Cost of revenues:",))
    except ValueError:
        raise _UnprovedHeadline("Rocket Lab's original revenue and cost columns are required.") from None

    periods = (("March 31,", None), ("June 30,", "Six Months Ended"), ("September 30,", "Nine Months Ended"),
               ("December 31,", "Years Ended"))
    for month_end, cumulative in periods:
        expected = (f"Three Months Ended {month_end}",)
        if cumulative:
            expected += (f"{cumulative} {month_end}",)
        if groups == expected:
            break
    else:
        raise _UnprovedHeadline("Rocket Lab must label the quarters separately from year-to-date amounts.")
    count = 2 * len(groups)
    if len(years) != count or (count == 4 and years[:2] != years[2:]) or revenue_start != 4 or cost_start <= revenue_start:
        raise _UnprovedHeadline("Rocket Lab must print current and prior quarter columns on the original statement.")
    ends = _two_year_ends(month_end, *years[:2])
    if re.search(rf"{re.escape(month_end.rstrip(',').upper())}, {years[0]} AND {years[1]}\Z", title[0]) is None:
        raise _UnprovedHeadline("Rocket Lab's statement title must corroborate the quarterly dates.")

    revenue_rows = statement[revenue_start + 1:cost_start]
    product = _printed_statement_amounts(revenue_rows, "Product revenues", count, dollars=True)
    services = _printed_statement_amounts(revenue_rows, "Service revenues", count)
    revenue = _printed_statement_amounts(revenue_rows, "Total revenues", count)
    cost = _printed_statement_amounts(statement, "Total cost of revenues", count)
    gross = _printed_statement_amounts(statement, "Gross profit", count)
    if any(total <= 0 or goods + service != total or total - expense != profit
           for goods, service, total, expense, profit in zip(product, services, revenue, cost, gross, strict=True)):
        raise _UnprovedHeadline("Rocket Lab's revenue components and gross profit must reconcile.")
    current, prior = _quarter_pair(ends, tuple(total / 1000 for total in revenue[:2]), current_index=0)
    current = replace(current, gross_profit=gross[0] / 1000, cost_of_revenue=cost[0] / 1000)
    prior = replace(prior, gross_profit=gross[1] / 1000, cost_of_revenue=cost[1] / 1000)

    # The exhibit prints dollar symbols. Keep the currency code unset.
    eps = None
    try:
        eps_start = statement.index(("Net loss per share attributable to Rocket Lab Corporation:",))
        shares_start = statement.index(("Weighted-average common shares outstanding:",), eps_start + 1)
        net = _printed_statement_amounts(statement[:eps_start], "Net loss", count, dollars=True, signed=True)
        diluted = _printed_statement_amounts(statement[eps_start:shares_start], "Basic and diluted", count,
                                             dollars=True, pattern=_PER_SHARE_AMOUNT, signed=True)
        shares = _printed_statement_amounts(statement[shares_start:], "Basic and diluted", count)
        eps = _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], None, current_index=0, shares_per_million=1000)
    except ValueError:
        pass
    return f"Three months ended {month_end.rstrip(',')}", current, prior, None, eps


def _microsoft_headline(visible):
    # This filing stacks statement cells vertically in the order used by the column headings.
    lines = visible.splitlines()
    issuer, heading, metric = _STATEMENTS[_MICROSOFT]
    signature = [issuer, heading, _MICROSOFT_UNITS]
    try:
        (start,) = (i + len(signature) for i in range(len(lines)) if lines[i:i + len(signature)] == signature)
        rows = lines[start:lines.index("COMPREHENSIVE INCOME STATEMENTS", start)]
        revenue_start, cost_start = (rows.index(label) for label in ("Revenue:", "Cost of revenue:"))
        eps_start, shares_start = (rows.index(label) for label in ("Earnings per share:", "Weighted average shares outstanding:"))
    except ValueError:
        raise _UnprovedHeadline("One original Microsoft income statement is required.") from None
    periods = {"September 30,": None, "December 31,": "Six Months Ended",
               "March 31,": "Nine Months Ended", "June 30,": "Twelve Months Ended"}
    month = rows[1] if len(rows) > 1 else None
    if month not in periods:
        raise _UnprovedHeadline("Microsoft's report must specify its fiscal quarter end.")
    columns = ["Three Months Ended", month]
    if periods[month]:
        columns.extend((periods[month], month))
    count = len(columns)
    years = rows[count:revenue_start]
    if rows[:count] != columns or len(years) != count or (count == 4 and years[:2] != years[2:]):
        raise _UnprovedHeadline("Microsoft's standalone quarter and cumulative columns do not agree.")
    if not revenue_start < cost_start < eps_start < shares_start:
        raise _UnprovedHeadline("Microsoft's original statement sections are out of order.")
    ends = _two_year_ends(month, *years[:2])

    def amounts(section, label, *, dollars=False, pattern=_AMOUNT, signed=False):
        positions = [i for i, field in enumerate(section) if field == label]
        if len(positions) != 1:
            raise _UnprovedHeadline("Microsoft's original statement must contain one matching line.")
        values = section[positions[0] + 1:positions[0] + 1 + count]
        if dollars:
            if any(not value.startswith("$") for value in values):
                raise _UnprovedHeadline("Microsoft's original values must retain the printed dollar signs.")
            values = [cell for value in values for cell in ("$", value[1:])]
        return _printed_statement_amounts([(label, *values)], label, count, dollars=dollars,
                                          pattern=pattern, signed=signed)

    sales = rows[revenue_start + 1:cost_start]
    product = amounts(sales, "Product", dollars=True)
    services = amounts(sales, "Service and other")
    revenue = amounts(sales, metric)
    costs = amounts(rows[cost_start:eps_start], "Total cost of revenue")
    gross = amounts(rows[cost_start:eps_start], "Gross margin")
    if any(p + s != r or r - c != g for p, s, r, c, g in zip(product, services, revenue, costs, gross, strict=True)):
        raise _UnprovedHeadline("Microsoft's reported revenue components, costs and gross margin do not reconcile.")
    current, prior = _quarter_pair(ends, revenue[:2], current_index=0)
    eps = None
    try:
        net = amounts(rows[cost_start:eps_start], "Net income", dollars=True, signed=True)
        per_share = amounts(rows[eps_start:shares_start], "Diluted", dollars=True, pattern=_PER_SHARE_AMOUNT, signed=True)
        shares = amounts(rows[shares_start:], "Diluted")
        eps = _confirmed_eps(ends, per_share[:2], net[:2], shares[:2], None, current_index=0)
    except _UnprovedHeadline:
        pass
    return f"Three months ended {month.rstrip(',')}", current, prior, None, eps


def extract_earnings_headline(source: IndexedDocument, response: FetchResponse, *, retrieved_at: str) -> EarningsHeadline | None:
    """Read immutable captured SEC bytes. Return None when any proof is absent."""
    try:
        html = _check_exhibit(source, response, retrieved_at)
        issuer, heading, metric_label = _STATEMENTS[source.filing.cik]
        cik = source.filing.cik
        width = {_NVIDIA: _NVIDIA_TABLE_WIDTH, _AMD: _PEER_TABLE_WIDTH, _BROADCOM: _PEER_TABLE_WIDTH}.get(cik, _TABLE_WIDTH)
        audit_label_offset = {_NVIDIA: 1, _CROWDSTRIKE: 1, _ZSCALER: 1, _ANALOG_DEVICES: 2}.get(cik, 0)
        parser = (_VisibleTextParser() if cik in {_HPE, _DELL, _LAM_RESEARCH, _APPLIED_MATERIALS, _ASTERA_LABS, _ARISTA, _CELESTICA, _MICROSOFT, _PALANTIR, _ROCKET_LAB, *_SOFTWARE_UNITS} else
                  _StatementParser(issuer, heading, width=width, audit_label_offset=audit_label_offset,
                                   ignore_hidden_padding=cik == _ANALOG_DEVICES))
        parser.feed(html)
        parser.close()
        visible = parser.visible_text()
        _reject_block_page(html, visible)
        if cik == _HPE:
            label, current, prior, currency, eps = _hpe_headline(visible)
        elif cik == _DELL:
            label, current, prior, currency, eps = _dell_headline(visible)
        elif cik == _LAM_RESEARCH:
            label, current, prior, currency, eps = _lam_research_headline(visible)
        elif cik == _APPLIED_MATERIALS:
            label, current, prior, currency, eps = _applied_materials_headline(visible)
        elif cik == _ASTERA_LABS:
            label, current, prior, currency, eps = _astera_labs_headline(visible)
        elif cik in {_ARISTA, _CELESTICA}:
            label, current, prior, currency, eps = _calendar_peer_headline(visible, arista=cik == _ARISTA)
        elif cik in _SOFTWARE_UNITS:
            label, current, prior, currency, eps = _software_headline(visible, cik)
        elif cik == _MICROSOFT:
            label, current, prior, currency, eps = _microsoft_headline(visible)
        elif cik == _PALANTIR:
            label, current, prior, currency, eps = _palantir_headline(visible)
        elif cik == _ROCKET_LAB:
            label, current, prior, currency, eps = _rocket_lab_headline(visible)
        elif cik in {_AMD, _BROADCOM}:
            label, current, prior, currency, eps = _extract_peer_table(parser, amd=cik == _AMD)
        elif cik == _NVIDIA:
            label, current, prior, currency = _extract_nvidia_table(parser)
            eps = _nvidia_diluted_eps(parser, currency)
        elif cik == _ZSCALER and parser.unit_label is None:
            label, current, prior, currency, eps = _zscaler_historical_headline(visible)
        elif cik in {_CROWDSTRIKE, _ZSCALER}:
            label, current, prior, currency, eps = _extract_thousand_dollar_table(parser, cik=cik)
        elif cik == _ANALOG_DEVICES:
            label, ends, revenue, eps = _analog_devices_quarters(parser)
            current, prior = _quarter_pair(ends, tuple(value / 1_000 for value in revenue[:2]), current_index=0)
            currency = "USD"
        else:
            label, current, prior, currency = _extract_table(parser, apple=cik == _APPLE, metric_label=metric_label)
            eps = _apple_diluted_eps(parser, currency) if cik == _APPLE else _alphabet_diluted_eps(parser, currency)
        filed = _stamp(source.filing.published_at, allow_date=True).date()
        # Reject a stale or mis-dated exhibit: the release must follow the quarter within 90 days.
        if not 0 <= (filed - current.period_end).days <= 90:
            return None
        outlook = _nvidia_outlook(visible, filed.year) if cik == _NVIDIA else None
        distribution = _nvidia_cash_distribution(visible, filed) if cik == _NVIDIA else None
        guidance = _broadcom_guidance(visible, current.period_end, filed) if cik == _BROADCOM else None
        income = _alphabet_operating_income(parser) if cik == _ALPHABET else None
        return EarningsHeadline(source, retrieved_at, sha256(response.body).hexdigest(), metric_label,
                                label, current, prior, 1_000_000, currency,
                                {_HPE: _HPE_UNITS, _DELL: _DELL_UNITS, _LAM_RESEARCH: _LAM_UNITS,
                                 _APPLIED_MATERIALS: _APPLIED_UNITS, _ASTERA_LABS: _ASTERA_UNITS,
                                 _ARISTA: _ARISTA_UNITS, _CELESTICA: _CELESTICA_UNITS, _MICROSOFT: _MICROSOFT_UNITS,
                                 _PALANTIR: _PALANTIR_UNITS, _ROCKET_LAB: _ROCKET_LAB_UNITS,
                                 **_SOFTWARE_UNITS}.get(cik) or parser.unit_label,
                                eps, outlook, distribution, guidance, income)
    except ValueError:
        return None


def verified_operating_income(symbol, published, revenue, income, now):
    """Re-check a stored GOOG operating-income record against its revenue record; return it or None.

    Exhibit, hash, currency and period ends must match the revenue record, and
    operating plus other income must equal pre-tax income in each period.
    """
    identity = {"schema_version", "exhibit_url", "source_sha256", "retrieved_at", "currency", "current", "prior"}
    fields = {"period_end", "operating_millions", "other_millions", "pretax_millions"}
    if symbol != "GOOG" or not isinstance(revenue, dict) or not isinstance(income, dict) or set(income) != identity:
        return None
    try:
        if (income["schema_version"] != "sec-earnings-operating-income-v1"
                or any(income[key] != revenue[key] for key in ("exhibit_url", "source_sha256", "currency"))
                or not _stamp(published, allow_date=True) <= _stamp(income["retrieved_at"]) <= now):
            return None
        for scope in ("current", "prior"):
            point = income[scope]
            if not isinstance(point, dict) or set(point) != fields or point["period_end"] != revenue[scope]["period_end"]:
                return None
            values = [point[key] for key in ("operating_millions", "other_millions", "pretax_millions")]
            if any(not isinstance(value, str) or not re.fullmatch(r"-?(?:0|[1-9][0-9]{0,13})", value) for value in values):
                return None
            operating, other, combined = map(Decimal, values)
            if operating + other != combined:
                return None
    except (KeyError, TypeError, ValueError):
        return None
    return income


def earnings_figures(report: EarningsHeadline) -> dict:
    """Encode the same reported figures for the filing monitor and earnings history."""
    identity = {"exhibit_url": report.source.source_url, "source_sha256": report.raw_sha256,
                "retrieved_at": report.retrieved_at, "currency": report.currency}
    revenue = {"schema_version": "sec-earnings-revenue-v1", **identity}
    for label, point in (("current", report.current), ("prior", report.prior)):
        revenue[label] = {"period_end": point.period_end.isoformat(), "amount_millions": format(point.amount, "f")}
        if point.gross_profit is not None and point.cost_of_revenue is not None:
            revenue[label].update(gross_profit_millions=format(point.gross_profit, "f"),
                                  cost_of_revenue_millions=format(point.cost_of_revenue, "f"))
    figures = {"revenue": revenue}
    if report.income is not None:
        income = {"schema_version": "sec-earnings-operating-income-v1", **identity}
        for label, period, point in zip(("current", "prior"), (report.current, report.prior), report.income):
            income[label] = {"period_end": period.period_end.isoformat(),
                             "operating_millions": format(point.operating, "f"),
                             "other_millions": format(point.other, "f"), "pretax_millions": format(point.before_tax, "f")}
        figures["operating_income"] = income
    if report.diluted_eps is not None:
        eps = report.diluted_eps
        encoded = {"schema_version": "sec-earnings-diluted-eps-v1", **identity,
                   "currency": eps.currency, "unit_label": eps.unit_label}
        for label, point in (("current", eps.current), ("prior", eps.prior)):
            encoded[label] = {"period_end": point.period_end.isoformat(), "amount_per_share": format(point.amount, "f")}
        figures["eps"] = encoded
    if report.outlook is not None:
        outlook = report.outlook
        figures["outlook"] = {"schema_version": "sec-nvidia-quarterly-outlook-v1", **identity,
                              "fiscal_year": outlook.fiscal_year, "fiscal_quarter": outlook.fiscal_quarter,
                              "reported_period_end": report.current.period_end.isoformat(),
                              "revenue_midpoint_millions": format(outlook.revenue_midpoint_millions, "f"),
                              "revenue_tolerance_percent": format(outlook.revenue_tolerance_percent, "f"),
                              "gross_margin_low": format(outlook.gross_margin_low, "f") if outlook.gross_margin_low is not None else None,
                              "gross_margin_high": format(outlook.gross_margin_high, "f") if outlook.gross_margin_high is not None else None,
                              "additional_week": outlook.additional_week,
                              "excludes_china_data_center_compute": outlook.excludes_china_data_center_compute}
        if outlook.reported_fiscal_period is not None:
            year, quarter = outlook.reported_fiscal_period
            figures["outlook"].update(reported_fiscal_year=year, reported_fiscal_quarter=quarter)
    if report.cash_distribution is not None:
        dividend = report.cash_distribution
        figures["cash_distribution"] = {"schema_version": "sec-quarterly-cash-distribution-v1", **identity, "currency": "USD",
                                        "reported_period_end": report.current.period_end.isoformat(),
                                        "amount_per_share": format(dividend.amount, "f"), "record_date": dividend.record_date.isoformat(),
                                        "payment_date": dividend.payment_date.isoformat()}
    if report.broadcom_guidance is not None:
        outlook = report.broadcom_guidance
        figures["guidance"] = {"schema_version": "sec-broadcom-quarterly-guidance-v1", **identity,
                               "reported_period_end": report.current.period_end.isoformat(),
                               "fiscal_year": outlook.fiscal_year, "fiscal_quarter": outlook.fiscal_quarter,
                               "target_period_end": outlook.target_period_end.isoformat(),
                               "approximate_revenue_millions": format(outlook.approximate_revenue_millions, "f"),
                               "non_gaap_operating_margin": None if outlook.non_gaap_operating_margin is None else format(outlook.non_gaap_operating_margin, "f")}
    return figures
