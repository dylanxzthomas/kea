"""Read one consolidated quarterly revenue comparison from a TSM SEC report.

Design: docs/design/data-sources.md
"""
from calendar import monthrange
from dataclasses import dataclass
from datetime import date, datetime
from decimal import Decimal, localcontext
from hashlib import sha256
import re
from zoneinfo import ZoneInfo

from .documents import (
    MAX_DOCUMENT_BYTES, MAX_NORMALIZED_CHARACTERS, DocumentClient, FetchResponse, _VisibleTextParser, _decode_html,
    _normalize_snapshot, _reject_block_page, validate_filing_url,
)
from .planned_source_acquisition import _unique_exhibit
from .research_api import COMPANY_BY_SYMBOL, ResearchError, valid_filing_date
from .source_documents import MAX_INDEX_BYTES, FilingIdentity, IndexedDocument, _stamp, bind_exhibit


_TSM_CIK = COMPANY_BY_SYMBOL["TSM"]["cik"]
_ISSUER = "taiwan semiconductor manufacturing company limited and subsidiaries"
_HEADING = "consolidated statements of comprehensive income"
_UNITS = "(in thousands of new taiwan dollars, except earnings per share)"
_INTERIM_PERIODS = {3: ("march", None), 6: ("june", "six"), 9: ("september", "nine")}
_STATEMENT_TAGS = {"table", "tbody", "thead", "tfoot", "tr", "td", "th"}
_LABEL = re.compile(r"net revenue(?: \(notes? [0-9]+(?:, [0-9]+)*(?: and [0-9]+)?\))?\Z", re.ASCII)
_AMOUNT = re.compile(r"\$?([1-9][0-9]{0,2}(?:,[0-9]{3}){0,5})\Z", re.ASCII)
_REGULATOR = (
    "international accounting standard 34 interim financial reporting endorsed and issued "
    "into effect by the financial supervisory commission of the republic of china"
)
_BASIS = "ias 34 interim financial reporting endorsed and issued into effect by the fsc"
_EDGAR_ZONE = ZoneInfo("America/New_York")
_EPS_NOTE = "25. earnings per share"
_EPS_AMOUNT = re.compile(r"\$(?:0|[1-9][0-9]{0,4})\.[0-9]{2}\Z", re.ASCII)


class TSMQuarterError(ValueError):
    """The filed statement could not establish the requested comparison."""


@dataclass(frozen=True)
class QuarterRevenue:
    """One quarter's consolidated revenue as printed, in thousands of TWD."""
    period_start: date
    period_end: date
    reported_thousands: Decimal

    @property
    def value_twd(self):
        """Revenue in whole TWD (printed thousands times 1,000)."""
        return Decimal(int(self.reported_thousands) * 1000)


@dataclass(frozen=True)
class TSMQuarterComparison:
    """Current versus prior-year quarter revenue from one TSMC interim report, with source receipt."""
    source: IndexedDocument
    filed_at: date
    retrieved_at: str
    report_sha256: str
    current: QuarterRevenue
    prior: QuarterRevenue
    unit: str = "TWD"
    accounting_basis: str = "Taiwan-endorsed IAS 34"
    scope: str = "consolidated"
    diluted_eps: tuple[Decimal, Decimal] | None = None

    @property
    def percent_change(self):
        """Year-over-year revenue change in percent, computed from the printed figures."""
        with localcontext() as context:
            context.prec = 40
            return (self.current.reported_thousands / self.prior.reported_thousands - 1) * 100


@dataclass(frozen=True)
class _Cell:
    text: str
    span: int


def _compact(text):
    return " ".join(text.casefold().split())


class _IncomeTableParser(_VisibleTextParser):
    """Keep column spans for the statement and a requested disclosure table."""
    def __init__(self, disclosure_heading=None):
        super().__init__()
        self.disclosure_heading = disclosure_heading
        self.tables = []
        self.context = None
        self.rows = None
        self.row = None
        self.cell = None
        self.span = None

    def handle_starttag(self, tag, attrs):
        super().handle_starttag(tag, attrs)
        if self.hidden:
            if self.rows is not None and tag in _STATEMENT_TAGS:
                raise TSMQuarterError("Hidden statement structure prevents column verification.")
            return
        if tag == "table":
            if self.rows is not None:
                raise TSMQuarterError("Nested statement tables are ambiguous.")
            preceding = "".join(self.parts[-80:])[-2048:]
            lines = [line for line in preceding.splitlines() if line.strip()]
            heading = _compact(" ".join(lines[-3:]))
            if _HEADING in heading or (self.disclosure_heading and heading.endswith(self.disclosure_heading)):
                if len(self.tables) >= 8:
                    raise TSMQuarterError("Too many candidate statement tables.")
                self.context = heading
                self.rows = []
        elif self.rows is not None and tag == "tr":
            if self.row is not None or len(self.rows) >= 128:
                raise TSMQuarterError("The statement table has ambiguous or oversized rows.")
            self.row = []
        elif self.rows is not None and tag in ("td", "th"):
            dimensions = [(key, value) for key, value in attrs if key in ("colspan", "rowspan")]
            attributes = dict(dimensions)
            width = attributes.get("colspan", "1")
            if (self.row is None or self.cell is not None or len(self.row) >= 48
                    or len(dimensions) != len(attributes) or attributes.get("rowspan", "1") != "1"
                    or not isinstance(width, str) or not re.fullmatch(r"[1-9][0-9]?", width, re.ASCII)
                    or int(width) > 48):
                raise TSMQuarterError("The statement table cell geometry is unsupported.")
            self.cell, self.span = [], int(width)

    def handle_data(self, text):
        super().handle_data(text)
        if self.cell is not None and not self.hidden:
            self.cell.append(text)

    def handle_endtag(self, tag):
        if self.rows is not None and not self.hidden:
            if tag in ("td", "th"):
                if self.cell is None or self.row is None:
                    raise TSMQuarterError("The statement table contains an unmatched cell.")
                self.row.append(_Cell(_compact("".join(self.cell)), self.span))
                self.cell = self.span = None
            elif tag == "tr":
                if not self.row or self.cell is not None:
                    raise TSMQuarterError("The statement table contains an incomplete row.")
                self.rows.append(tuple(self.row))
                self.row = None
            elif tag == "table":
                if self.row is not None or self.cell is not None:
                    raise TSMQuarterError("The statement table is incomplete.")
                self.tables.append((self.context, tuple(self.rows)))
                self.context = self.rows = None
        super().handle_endtag(tag)


def _coordinates(row):
    offset = 0
    for cell in row:
        end = offset + cell.span
        if cell.text:
            yield offset, end, cell.text
        offset = end


def _table_values(rows, period_end):
    # Empty spacing rows are common in the filed rendering. Every meaningful
    # header still has to align to the exact same table width as the fact row.
    width = sum(cell.span for cell in rows[-1])
    if len(rows) != 4 or width > 48 or any(sum(cell.span for cell in row) != width for row in rows):
        raise TSMQuarterError("The filed revenue header and row have inconsistent widths.")
    groups, years, headings, revenue = (list(_coordinates(row)) for row in rows)
    month, totals = _INTERIM_PERIODS[period_end.month]
    day = f"{month} {period_end.day}"
    labels = [f"for the three months ended {day}"]
    if totals is not None:
        labels.append(f"for the {totals} months ended {day}")
    # The March-only official template omits "For the".
    actual_groups = [name for _, _, name in groups]
    if totals is None and actual_groups == [f"three months ended {day}"]:
        labels = actual_groups
    expected_years = [str(period_end.year), str(period_end.year - 1)]
    if (actual_groups != labels or len(headings) != 4 * len(labels)
            or [name for _, _, name in years] != expected_years * len(labels)
            or len(revenue) != len(headings) + 1 or revenue[0][:2] != (0, 1)):
        raise TSMQuarterError("The fiscal groups, comparison years or amount columns are ambiguous.")
    data_cells = {(start, end): value for start, end, value in revenue[1:]}
    values = []
    for group_index, (group_start, group_end, _) in enumerate(groups):
        for start, end, _ in years[2 * group_index:2 * group_index + 2]:
            if not group_start <= start < end <= group_end:
                raise TSMQuarterError("The comparison year is outside its fiscal period group.")
            columns = [(left, right, label) for left, right, label in headings if start <= left < right <= end]
            if len(columns) != 2 or [label for _, _, label in columns] != ["amount", "%"]:
                raise TSMQuarterError("Each fiscal year must contain one amount and one percentage.")
            amount, percentage = columns
            if any(right - left != 1 for left, right, _ in columns):
                raise TSMQuarterError("A revenue figure spans ambiguous table columns.")
            raw = data_cells.get(amount[:2], "")
            match = _AMOUNT.fullmatch(raw)
            if match is None or data_cells.get(percentage[:2]) not in {"100", "100%"}:
                raise TSMQuarterError("The revenue amount and percentage do not match the filed columns.")
            values.append(Decimal(match[1].replace(",", "")))
    return values[0], values[1]


def _quarter_tables(html, period_end, *, disclosure_heading=None):
    parser = _IncomeTableParser(disclosure_heading)
    parser.feed(html)
    parser.close()
    if parser.rows is not None:
        raise TSMQuarterError("The statement table was not closed.")
    visible = parser.visible_text()
    if not 0 < len(visible) <= MAX_NORMALIZED_CHARACTERS:
        raise TSMQuarterError("The normalized statement is empty or too large.")
    _reject_block_page(html, visible)
    norm = re.sub(r"[^a-z0-9]+", " ", visible.casefold())
    section = "statement of compliance"
    if norm.count(section) != 1 or _REGULATOR not in norm or _BASIS not in norm.split(section, 1)[1][:1200]:
        raise TSMQuarterError("The statement does not establish Taiwan-endorsed IAS 34 accounting.")
    matches = []
    for context, rows in parser.tables:
        populated = [row for row in rows if any(cell.text for cell in row)]
        for index, row in enumerate(populated):
            if row and _LABEL.fullmatch(row[0].text):
                matches.append((context, populated[:index + 1]))
    if len(matches) != 1 or not matches[0][0].endswith(f"{_ISSUER} {_HEADING} {_UNITS}"):
        raise TSMQuarterError("A unique consolidated TSM revenue row in thousands of TWD is required.")
    return _table_values(matches[0][1], period_end), parser.tables


def _reported_diluted_eps(tables, period_end):
    headings = f"{_ISSUER} {_HEADING} {_UNITS}"
    income_tables, eps_tables, notes = [], [], []
    for context, table in tables:
        rows = [list(_coordinates(row)) for row in table if any(cell.text for cell in row)]
        if context.endswith(_EPS_NOTE):
            notes.append(rows)
        if not context.endswith(headings):
            continue
        if any(_LABEL.fullmatch(row[0][2]) for row in rows):
            income_tables.append(rows)
        if any(row[0][2] == "diluted earnings per share" for row in rows):
            eps_tables.append(rows)
    if len(notes) != 1 or len(income_tables) != 1 or len(eps_tables) != 1:
        return None
    income, statement = income_tables[0], eps_tables[0]
    note = notes[0]
    headings_at = [i for i, row in enumerate(statement) if row == [(0, 1, "earnings per share (nt$, note 25)")]]
    if len(note) != 4 or statement[:3] != income[:3] or len(headings_at) != 1:
        return None
    starts = [start for start, _, label in income[2] if label == "amount"]
    slotted = [(column, column + 1) for column in starts]
    if len(slotted) not in (2, 4):
        return None
    start = headings_at[0] + 1
    month, total = _INTERIM_PERIODS[period_end.month]
    label = f"{month} {period_end.day}"
    groups = [(1, 4, f"three months ended {label}")] if total is None else [
        (2, 5, f"three months ended {label}"), (6, 9, f"{total} months ended {label}"),
    ]
    note_columns = [(i, i + 1) for i in ((1, 3) if total is None else (2, 4, 6, 8))]
    years = [str(period_end.year), str(period_end.year - 1)] * len(groups)
    if note[:2] != [groups, [(left, right, year) for (left, right), year in zip(note_columns, years)]]:
        return None

    def read(rows, labels, columns):
        if len(rows) != 2:
            return None
        result = []
        for row, label in zip(rows, labels):
            if (not row or row[0] != (0, 1, label) or [(a, b) for a, b, _ in row[1:]] != columns
                    or any(not _EPS_AMOUNT.fullmatch(value) for _, _, value in row[1:])):
                return None
            result.append(tuple(Decimal(value[1:]) for _, _, value in row[1:]))
        return result

    printed = read(statement[start:start + 2], ("basic earnings per share", "diluted earnings per share"), slotted)
    footnote = read(note[2:], ("basic eps", "diluted eps"), note_columns)
    if printed is None or printed != footnote:
        return None
    return printed[1][:2]


def _check_filing(filing):
    if not isinstance(filing, FilingIdentity) or filing.cik != _TSM_CIK or filing.form != "6-K":
        raise TSMQuarterError("Only a verified TSM Form 6-K may select this report.")


def _check_response(response, url, size):
    if (not isinstance(response, FetchResponse) or type(response.status) is not int or response.status != 200
            or response.final_url != validate_filing_url(url)
            or type(response.body) is not bytes or not 0 < len(response.body) <= size
            or not isinstance(response.content_type, str) or not isinstance(response.content_encoding, str)
            or response.content_encoding.strip().lower() not in {"", "identity"}):
        raise TSMQuarterError("A direct bounded SEC HTML response is required.")


def _index_context(filing, index, retrieved_at):
    _check_response(index, filing.index_url, MAX_INDEX_BYTES)
    selection = _unique_exhibit(index)
    if selection is None:
        raise TSMQuarterError("The SEC index must bind one unique EX-99.1.")
    source = bind_exhibit(index.body, index_url=filing.index_url, retrieved_at=retrieved_at,
                          content_type=index.content_type, filing=filing, selection=selection)
    text, _ = _normalize_snapshot(index.body, index.content_type)
    dates = []
    for label in ("Filing Date", "Period of Report"):
        values = re.findall(rf"\b{label}\s+([0-9]{{4}}-[0-9]{{2}}-[0-9]{{2}})\b", text, re.ASCII)
        if len(values) != 1 or not valid_filing_date(values[0]):
            raise TSMQuarterError("The exact SEC filing and interim period dates are required.")
        dates.append(date.fromisoformat(values[0]))
    filed_at, period_end = dates
    stamps = re.findall(r"\bAccepted\s+([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})\b", text, re.ASCII)
    if len(stamps) != 1:
        raise TSMQuarterError("The SEC index must identify one acceptance clock.")
    accepted = datetime.strptime(stamps[0], "%Y-%m-%d %H:%M:%S").replace(tzinfo=_EDGAR_ZONE)
    metadata_matches = (date.fromisoformat(filing.published_at) == filed_at if valid_filing_date(filing.published_at)
                        else _stamp(filing.published_at).replace(microsecond=0) == accepted)
    acquired = _stamp(retrieved_at).astimezone(_EDGAR_ZONE)
    if (source.index_listed_bytes > MAX_DOCUMENT_BYTES or not metadata_matches
            or not period_end <= accepted.date() <= filed_at <= acquired.date() or accepted > acquired
            or period_end.month not in _INTERIM_PERIODS
            or period_end.day != monthrange(period_end.year, period_end.month)[1] or period_end.year < 2):
        raise TSMQuarterError("The SEC filing clocks, interim period or exhibit size do not match.")
    return source, filed_at, period_end


def _extract_report(source, filed_at, period_end, report, retrieved_at):
    _check_response(report, source.source_url, MAX_DOCUMENT_BYTES)
    if _stamp(retrieved_at) < _stamp(source.index_retrieved_at):
        raise TSMQuarterError("Report retrieval cannot precede verification of its SEC index.")
    html = _decode_html(report.body, report.content_type)
    try:
        values, tables = _quarter_tables(html, period_end, disclosure_heading=_EPS_NOTE)
        diluted_eps = _reported_diluted_eps(tables, period_end)
    except TSMQuarterError:
        # The consolidated revenue remains usable if an additional EPS note has an unsupported layout.
        values, _ = _quarter_tables(html, period_end)
        diluted_eps = None
    ends = (period_end, period_end.replace(year=period_end.year - 1))
    current, prior = (QuarterRevenue(end.replace(month=end.month - 2, day=1), end, value)
                      for end, value in zip(ends, values))
    return TSMQuarterComparison(source, filed_at, retrieved_at, sha256(report.body).hexdigest(), current, prior,
                                diluted_eps=diluted_eps)


def extract_tsm_quarter(filing: FilingIdentity, *, index: FetchResponse, index_retrieved_at: str,
                        report: FetchResponse, report_retrieved_at: str) -> TSMQuarterComparison:
    """Validate a pair of already acquired SEC responses with their original clocks."""
    _check_filing(filing)
    try:
        source, filed_at, period_end = _index_context(filing, index, index_retrieved_at)
        return _extract_report(source, filed_at, period_end, report, report_retrieved_at)
    except TSMQuarterError:
        raise
    except (ResearchError, ValueError, RecursionError) as exc:
        raise TSMQuarterError("The SEC index or quarterly statement could not be verified.") from exc


def acquire_tsm_quarter(filing: FilingIdentity, *, document_client: DocumentClient) -> TSMQuarterComparison:
    """Fetch only the exact server-selected SEC index and its bound exhibit."""
    _check_filing(filing)
    if not isinstance(document_client, DocumentClient):
        raise TSMQuarterError("An explicitly configured SEC document client is required.")
    try:
        index, fetched = document_client._acquire(
            filing.index_url, published_at=filing.published_at, max_bytes=MAX_INDEX_BYTES,
        )
        source, filed_at, period_end = _index_context(filing, index, fetched)
        report, retrieved = document_client._acquire(source.source_url, published_at=filing.published_at)
        return _extract_report(source, filed_at, period_end, report, retrieved)
    except TSMQuarterError:
        raise
    except (ResearchError, ValueError, RecursionError) as exc:
        raise TSMQuarterError("The SEC index or quarterly statement could not be verified.") from exc
