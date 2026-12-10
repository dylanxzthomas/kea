"""Read TSMC's same-month revenue comparison from an exact SEC 6-K primary.

Design: docs/design/data-sources.md
"""
from calendar import monthrange
from dataclasses import dataclass, field
from datetime import date, timedelta
from decimal import Decimal
from hashlib import sha256
import re
from zoneinfo import ZoneInfo

from .documents import DocumentError, FetchResponse, _VisibleTextParser, _decode_html, _reject_block_page
from .research_api import COMPANY_BY_SYMBOL
from .source_documents import FilingIdentity, _stamp


_TSM_CIK = COMPANY_BY_SYMBOL["TSM"]["cik"]
_EDGAR_ZONE = ZoneInfo("America/New_York")
_ISSUER = "Taiwan Semiconductor Manufacturing Company Limited"
_HEADING = "1. Revenue (in NT$ thousands)"
_UNIT = "NT$ thousands"
_MONTHS = ("January", "February", "March", "April", "May", "June",
           "July", "August", "September", "October", "November", "December")
_MONTH_LABELS = ("Jan.", "Feb.", "Mar.", "Apr.", "May", "Jun.",
                 "Jul.", "Aug.", "Sep.", "Oct.", "Nov.", "Dec.")
MAX_TSM_MONTHLY_BYTES = 512_000
_FILENAME = re.compile(r"tsm-revenue([0-9]{4})([0-9]{2})([0-9]{2})\.htm\Z", re.ASCII)
_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,4})\Z", re.ASCII)
_ENVELOPE = re.compile(rb"\A<DOCUMENT>\r?\n<TYPE>6-K\r?\n<SEQUENCE>1\r?\n"
                       rb"<FILENAME>(tsm-revenue[0-9]{8}\.htm)\r?\n<DESCRIPTION>6-K\r?\n<TEXT>\r?\n")
_ENVELOPE_END = re.compile(rb"\r?\n</TEXT>\r?\n</DOCUMENT>(?:\r?\n)?\Z")
_NESTED_ENVELOPE = re.compile(rb"(?:\A|\n)</?(?:DOCUMENT|TEXT)>\r?(?:\n|\Z)")
_TABLE_TAGS = {"table", "thead", "tbody", "tfoot", "tr", "td", "th"}
_WIDTH = 12
_HEADERS = ((0, 3), (3, 6), (6, 9), (9, 12))
_COLUMNS = ((0, 3), (3, 6), (6, 8), (9, 11))


@dataclass(frozen=True)
class ReportedMonthRevenue:
    """One month's net revenue as printed (thousands of TWD) and the month end."""
    period_end: date
    amount: Decimal


@dataclass(frozen=True)
class TSMMonthlyRevenue:
    """A month's revenue and the same month a year earlier, from one TSMC 6-K, with source receipt."""
    source: FilingIdentity
    retrieved_at: str
    raw_sha256: str
    current: ReportedMonthRevenue
    prior: ReportedMonthRevenue
    currency: str = field(default="TWD", init=False)
    scale: int = field(default=1000, init=False)
    metric_label: str = field(default="Net Revenue", init=False)
    unit_label: str = field(default=_UNIT, init=False)

    @property
    def source_url(self) -> str:
        return self.source.document_url(self.source.primary_filename)


class _MonthlyTable(_VisibleTextParser):
    def __init__(self):
        super().__init__()
        self.table_depth = 0
        self.rows = None
        self.statement = None
        self.row = None
        self.width = 0
        self.cell = None

    def handle_starttag(self, tag, attrs):
        super().handle_starttag(tag, attrs)
        if self.hidden:
            if self.rows is not None and tag in _TABLE_TAGS:
                raise ValueError("Hidden structure prevents monthly revenue column binding.")
            return
        if tag == "table":
            self.table_depth += 1
            if self.rows is not None:
                raise ValueError("A nested monthly revenue table is ambiguous.")
            lines = [line.strip() for line in "".join(self.parts[-80:])[-1600:].splitlines() if line.strip()]
            if lines[-1:] == [_HEADING]:
                if self.statement is not None or self.table_depth != 1:
                    raise ValueError("Exactly one top-level monthly revenue table is required.")
                self.rows = []
        elif self.rows is not None and tag == "tr":
            if self.row is not None or len(self.rows) >= 8:
                raise ValueError("The monthly revenue table has ambiguous or oversized rows.")
            self.row, self.width = {}, 0
        elif self.rows is not None and tag in {"td", "th"}:
            dimensions = [(name, value) for name, value in attrs if name in {"colspan", "rowspan"}]
            attributes = dict(dimensions)
            span = attributes.get("colspan", "1")
            if (self.row is None or self.cell is not None or len(dimensions) != len(attributes)
                    or attributes.get("rowspan", "1") != "1" or not isinstance(span, str)
                    or not re.fullmatch(r"[1-9][0-9]?", span, re.ASCII) or self.width + int(span) > _WIDTH):
                raise ValueError("The monthly revenue table has unsupported cell geometry.")
            self.cell = tag, int(span), []

    def handle_data(self, data):
        super().handle_data(data)
        if self.cell is not None and not self.hidden:
            self.cell[2].append(data)

    def handle_endtag(self, tag):
        if not self.hidden:
            if self.rows is not None and tag in {"td", "th"}:
                if self.row is None or self.cell is None or tag != self.cell[0]:
                    raise ValueError("The monthly revenue table has an unmatched cell.")
                _, span, parts = self.cell
                end = self.width + span
                value = " ".join("".join(parts).split())
                if value:
                    self.row[self.width, end] = value
                self.width, self.cell = end, None
            elif self.rows is not None and tag == "tr":
                if self.row is None or self.cell is not None or self.width == 0:
                    raise ValueError("The monthly revenue table has an incomplete row.")
                self.rows.append((self.width, self.row))
                self.row = None
            elif tag == "table":
                self.table_depth -= 1
                if self.table_depth < 0 or self.row is not None or self.cell is not None:
                    raise ValueError("The monthly revenue table is incomplete.")
                if self.rows is not None:
                    self.statement, self.rows = self.rows, None
        super().handle_endtag(tag)


def _primary_html(source, response, retrieved_at):
    if not isinstance(source, FilingIdentity) or source.cik != _TSM_CIK or source.form != "6-K":
        raise ValueError("A verified TSMC primary Form 6-K descriptor is required.")
    filename = _FILENAME.fullmatch(source.primary_filename)
    if filename is None:
        raise ValueError("The verified primary filename does not identify a monthly revenue report.")
    filing_date = date(*(int(part) for part in filename.groups()))
    published = _stamp(source.published_at, allow_date=True)
    published_date = published.date() if len(source.published_at) == 10 else published.astimezone(_EDGAR_ZONE).date()
    if (filing_date != published_date or _stamp(retrieved_at) < published
            or not isinstance(response, FetchResponse) or type(response.status) is not int or response.status != 200
            or response.final_url != source.document_url(source.primary_filename)
            or type(response.body) is not bytes or not 0 < len(response.body) <= MAX_TSM_MONTHLY_BYTES
            or not isinstance(response.content_type, str) or not isinstance(response.content_encoding, str)
            or response.content_encoding.strip().lower() not in {"", "identity"}):
        raise ValueError("A bounded direct response for the exact primary report is required.")
    start, end = _ENVELOPE.match(response.body), _ENVELOPE_END.search(response.body)
    if start is None or end is None or start.end() >= end.start() or start[1].decode("ascii") != source.primary_filename:
        raise ValueError("The primary envelope conflicts with the verified filing descriptor.")
    body = response.body[start.end():end.start()]
    if _NESTED_ENVELOPE.search(body):
        raise ValueError("The response contains more than one SEC document envelope.")
    return _decode_html(body, response.content_type), filing_date


def _months_and_values(html, filing_date):
    parser = _MonthlyTable()
    parser.feed(html)
    parser.close()
    visible = parser.visible_text()
    _reject_block_page(html, visible)
    if parser.table_depth or parser.rows is not None or parser.statement is None:
        raise ValueError("A complete filed NT$ thousands revenue table is required.")
    current_end = filing_date.replace(day=1) - timedelta(days=1)
    prior_year = current_end.year - 1
    prior_end = date(prior_year, current_end.month, monthrange(prior_year, current_end.month)[1])
    month_name = _MONTHS[current_end.month - 1]
    month_label = _MONTH_LABELS[current_end.month - 1]
    heading = f"TSMC {month_name} {current_end.year} Revenue Report"
    report_month = (
        "This is to report the changes or status of 1) revenue, 2) funds lent to other parties, "
        "3) endorsements and guarantees, and 4) financial derivative transactions for "
        f"{month_name} {current_end.year} (“Current Month”)."
    )
    lines = [line for raw in visible.splitlines() if (line := " ".join(raw.split()))]
    if lines.count(heading) != 1 or lines.count(_HEADING) != 1:
        raise ValueError("The monthly revenue report and precise unit heading must each be unique.")
    statement_index = lines.index(_HEADING)
    if (statement_index < 3 or lines.index(heading) >= statement_index - 3
            or lines[statement_index - 3:statement_index - 1] != [_ISSUER, report_month]
            or not lines[statement_index - 1].startswith("Note: “Outstanding” herein")):
        raise ValueError("The issuer and report must both identify the same month as the primary filing.")

    rows = [(width, cells) for width, cells in parser.statement if cells]
    supported_count = len(rows) == 3 or (current_end.month == 1 and len(rows) == 2)
    if not supported_count or any(width != _WIDTH for width, _ in rows):
        raise ValueError("The revenue table must contain the monthly row and any distinct cumulative row.")
    headings, month = (cells for _, cells in rows[:2])
    cumulative = rows[2][1] if len(rows) == 3 else None
    if (tuple(headings) != _HEADERS or list(headings.values()) != ["Period", "Items", str(current_end.year), str(prior_year)]
            or tuple(month) != _COLUMNS or (cumulative is not None and tuple(cumulative) != _COLUMNS)):
        raise ValueError("The exact years and amount columns must align with the same-month revenue row.")
    period_column, item_column, current_column, prior_column = _COLUMNS
    if month[period_column] != month_label or month[item_column] != "Net Revenue":
        raise ValueError("The exact same-month revenue row is required.")
    if cumulative is not None and (not re.fullmatch(r"Jan\. *~ *" + re.escape(month_label), cumulative[period_column])
                                   or cumulative[item_column] != "Net Revenue"):
        raise ValueError("The monthly and cumulative revenue rows are ambiguous.")
    values = []
    for column in (current_column, prior_column):
        if not _AMOUNT.fullmatch(month[column]) or (cumulative is not None and not _AMOUNT.fullmatch(cumulative[column])):
            raise ValueError("Revenue must be printed as a whole amount in NT$ thousands.")
        amount = Decimal(month[column].replace(",", ""))
        if cumulative is not None:
            cumulative_amount = Decimal(cumulative[column].replace(",", ""))
            if cumulative_amount < amount or (current_end.month == 1 and cumulative_amount != amount):
                raise ValueError("The cumulative row contradicts the same-month revenue row.")
        values.append(amount)
    return ReportedMonthRevenue(current_end, values[0]), ReportedMonthRevenue(prior_end, values[1])


def extract_tsm_monthly_revenue(source: FilingIdentity, response: FetchResponse, *, retrieved_at: str) -> TSMMonthlyRevenue | None:
    """Read already-acquired public source bytes. Return None for unsupported reports."""
    try:
        html, filing_date = _primary_html(source, response, retrieved_at)
        current, prior = _months_and_values(html, filing_date)
        return TSMMonthlyRevenue(source, retrieved_at, sha256(response.body).hexdigest(), current, prior)
    except (DocumentError, ValueError, RecursionError):
        return None
