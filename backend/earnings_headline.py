"""Extract directly reported quarterly figures from supported SEC earnings exhibits."""
from dataclasses import dataclass
from datetime import date
from decimal import Decimal
from hashlib import sha256
import re

from .documents import FetchResponse, _VisibleTextParser, _decode_html, _reject_block_page
from .source_documents import IndexedDocument, _stamp


_APPLE = "0000320193"
_ALPHABET = "0001652044"
_NVIDIA = "0001045810"
_STATEMENTS = {
    _APPLE: ("Apple Inc.", "CONDENSED CONSOLIDATED STATEMENTS OF OPERATIONS (Unaudited)", "Total net sales (1)"),
    _ALPHABET: ("Alphabet Inc.", "CONSOLIDATED STATEMENTS OF INCOME", "Revenues"),
    _NVIDIA: ("NVIDIA CORPORATION", "CONDENSED CONSOLIDATED STATEMENTS OF INCOME", "Revenue"),
}
_MAX_EXHIBIT_BYTES = 2_000_000
_TABLE_WIDTH = 24
_PERIOD_COLUMNS = ((3, 6), (9, 12), (15, 18), (21, 24))
_QUARTER_GROUP = (3, 12)
_TOTALS_GROUP = (15, 24)
_NVIDIA_TABLE_WIDTH = 30
_NVIDIA_PERIOD_COLUMNS = ((9, 12), (15, 18), (21, 24), (27, 30))
_NVIDIA_QUARTER_GROUP = (9, 18)
_NVIDIA_TOTALS_GROUP = (21, 30)
_TABLE_TAGS = {"table", "thead", "tbody", "tfoot", "tr", "td", "th"}
_MONTHS = ("January", "February", "March", "April", "May", "June",
           "July", "August", "September", "October", "November", "December")
_MONTH = "(" + "|".join(_MONTHS) + ")"
_FULL_DATE = re.compile(_MONTH + r" ([1-9][0-9]?),\s*([0-9]{4})\Z", re.ASCII)
_MONTH_DAY = re.compile(_MONTH + r" ([1-9][0-9]?),\Z", re.ASCII)
_QUARTER_END = re.compile(r"Quarter Ended " + _MONTH + r" ([1-9][0-9]?),\Z", re.ASCII)
_YEAR = re.compile(r"[0-9]{4}\Z", re.ASCII)
_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,4})\Z", re.ASCII)
_UNITS = re.compile(
    r"\(In millions(?P<usd> of (?:U\.S\. dollars|US dollars|USD))?, "
    r"(?P<exception>except number of shares, which are reflected in thousands, and per-share amounts"
    r"|except per share amounts(?:, unaudited)?)\)\Z",
    re.ASCII,
)
_NVIDIA_UNITS = re.compile(r"\(In millions(?P<usd> of (?:U\.S\. dollars|US dollars|USD))?, except per share data\)\Z", re.ASCII)
_ENVELOPE = re.compile(
    rb"\A<DOCUMENT>\r?\n<TYPE>(EX-99\.[12])\r?\n<SEQUENCE>([1-9][0-9]{0,2})\r?\n"
    rb"<FILENAME>([A-Za-z0-9_.-]{1,200})\r?\n<DESCRIPTION>[^<>\r\n]{1,200}\r?\n<TEXT>\r?\n"
)
_ENVELOPE_END = re.compile(rb"\r?\n</TEXT>\r?\n</DOCUMENT>(?:\r?\n)?\Z")
_NESTED_ENVELOPE = re.compile(rb"(?:\A|\n)</?(?:DOCUMENT|TEXT)>\r?(?:\n|\Z)")


class _UnprovedHeadline(ValueError):
    pass


@dataclass(frozen=True)
class ReportedQuarterRevenue:
    period_end: date
    amount: Decimal


@dataclass(frozen=True)
class ReportedQuarterEPS:
    period_end: date
    amount: Decimal


@dataclass(frozen=True)
class ReportedDilutedEPS:
    current: ReportedQuarterEPS
    prior: ReportedQuarterEPS
    currency: str | None
    unit_label: str = "reported dollars per diluted share"


@dataclass(frozen=True)
class EarningsHeadline:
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


@dataclass(frozen=True)
class _Row:
    width: int
    cells: dict[tuple[int, int], str]


class _StatementParser(_VisibleTextParser):
    """Select the named consolidated statement and preserve visible cell spans."""

    def __init__(self, issuer, heading, *, width=_TABLE_WIDTH, separate_audit_label=False):
        super().__init__()
        self.issuer, self.heading = issuer, heading
        self.maximum_width = width
        self.separate_audit_label = separate_audit_label
        self.unit_label = None
        self.rows = []
        self.in_statement = False
        self.row = None
        self.cell = None
        self.width = 0
        self.hidden_padding = False
        self.table_depth = 0

    def handle_starttag(self, tag, attrs):
        super().handle_starttag(tag, attrs)
        if self.hidden:
            if not self.in_statement:
                return
            if (tag == "td" and self.row is not None and self.cell is None
                    and len(attrs) == 2 and dict(attrs) == {"colspan": "3", "style": "display:none"}):
                # The SEC HTML has trailing empty Wdesk padding in quarter-only layouts.
                if self.width + 3 > self.maximum_width:
                    raise _UnprovedHeadline("The hidden padding exceeds the table width.")
                self.cell, self.hidden_padding = (tag, 3, [], True), True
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
            if self.separate_audit_label:
                if context[-1:] != ["(Unaudited)"]:
                    return
                context = context[:-1]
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
            if (self.row is None or self.cell is not None or self.hidden_padding or len(values) != len(dimensions)
                    or values.get("rowspan", "1") != "1" or not isinstance(span, str)
                    or not re.fullmatch(r"[1-9][0-9]?", span, re.ASCII)
                    or self.width + int(span) > self.maximum_width):
                raise _UnprovedHeadline("The statement has unsupported cell geometry.")
            self.cell = (tag, int(span), [], False)

    def handle_data(self, data):
        super().handle_data(data)
        if self.cell is not None:
            if self.cell[3] and data.strip():
                raise _UnprovedHeadline("Hidden padding cannot contain revenue or header text.")
            if not self.hidden:
                self.cell[2].append(data)

    def handle_endtag(self, tag):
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
                if self.row is None or self.cell is not None or not self.width:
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
        expected = "Year Ended " if month == 12 else "Year To Date "
        if totals is not None and totals != expected + suffix:
            raise _UnprovedHeadline("Alphabet's cumulative group conflicts with its quarter header.")
        ends = tuple(date(int(year), month, day) for year in labels[:2])
    return label, ends, count


def _amounts(row, label, count, *, dollars, width=_TABLE_WIDTH, period_columns=_PERIOD_COLUMNS,
             number_pattern=_AMOUNT, label_start=0):
    offsets = [column[0] for column in period_columns[:count]]
    symbols = {(offset, offset + 1): "$" for offset in offsets} if dollars else {}
    columns = [(offset + int(dollars), offset + 2) for offset in offsets]
    expected = {(label_start, period_columns[0][0]): label, **symbols}
    if (row.width != width or set(row.cells) != (set(expected) | set(columns))
            or any(row.cells[coord] != text for coord, text in expected.items())):
        raise _UnprovedHeadline("The statement values do not occupy the exact reported columns.")
    amounts = [row.cells[column] for column in columns]
    if any(not number_pattern.fullmatch(value) for value in amounts):
        raise _UnprovedHeadline("The reported values must use the supported number format.")
    return tuple(Decimal(value.replace(",", "")) for value in amounts)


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
    return label, current, prior, "USD" if units["usd"] is not None else None


def apple_earnings_revenue_categories(response, *, filename, sequence):
    """Read the category footnote against the same statement's printed column groups."""
    html = _exhibit_html(response, sequence, filename)
    issuer, heading, label = _STATEMENTS[_APPLE]
    parser = _StatementParser(issuer, heading)
    parser.feed(html)
    parser.close()
    _reject_block_page(html, parser.visible_text())
    _, current, prior, _ = _extract_table(parser, apple=True, metric_label=label)
    rows = [row for row in parser.rows if row.cells]
    _, _, count = _quarter_headers(rows[0], rows[1], apple=True)
    marker = {(0, 3): "(1) Net sales by category:"}
    matches = [index for index, row in enumerate(rows) if row.cells == marker]
    fields = (("iphone", "iPhone"), ("mac", "Mac"), ("ipad", "iPad"),
              ("wearables_home_accessories", "Wearables, Home and Accessories"), ("services", "Services"))
    if len(matches) != 1 or len(rows) != matches[0] + len(fields) + 2:
        raise _UnprovedHeadline("A unique and complete Apple category footnote is required.")
    values = {field: _amounts(rows[matches[0] + offset], title, count, dollars=offset == 1)
              for offset, (field, title) in enumerate(fields, start=1)}
    totals = _amounts(rows[-1], "Total net sales", count, dollars=True)
    if (totals != _amounts(rows[5], label, count, dollars=False)
            or any(sum(amounts) != total for amounts, total in zip(zip(*values.values()), totals))):
        raise _UnprovedHeadline("Apple's category footnote does not reconcile to net sales.")
    return (current.period_end.isoformat(), prior.period_end.isoformat()), tuple(
        (totals[index] * 1_000_000, {field: amounts[index] * 1_000_000 for field, amounts in values.items()})
        for index in range(2)
    )


def _nvidia_periods(group, month_days, years):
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
    if any(row.width != _NVIDIA_TABLE_WIDTH or set(row.cells) != set(columns) for row in (month_days, years)):
        raise _UnprovedHeadline("NVIDIA's printed month/day and year rows must identify the same columns.")

    dates = []
    for column in columns:
        month_day = _MONTH_DAY.fullmatch(month_days.cells[column])
        year = years.cells[column]
        if month_day is None or not _YEAR.fullmatch(year):
            raise _UnprovedHeadline("NVIDIA's full printed quarter dates are required.")
        dates.append(date(int(year), _MONTHS.index(month_day[1]) + 1, int(month_day[2])))
    if cumulative is not None and dates[:2] != dates[2:]:
        raise _UnprovedHeadline("NVIDIA's cumulative dates do not match its quarterly dates.")
    return quarter, tuple(dates[:2]), len(columns)


def _extract_nvidia_table(parser):
    if parser.in_statement or parser.table_depth or parser.unit_label is None:
        raise _UnprovedHeadline("No complete consolidated NVIDIA statement was verified.")
    units = _NVIDIA_UNITS.fullmatch(parser.unit_label)
    if units is None:
        raise _UnprovedHeadline("The NVIDIA consolidated income statement's unit is required.")
    rows = [row for row in parser.rows if row.cells]
    matches = [index for index, row in enumerate(rows) if "Revenue" in row.cells.values()]
    if len(rows) < 6 or matches != [3]:
        raise _UnprovedHeadline("The consolidated statement must have one revenue row after its three headers.")
    label, ends, count = _nvidia_periods(*rows[:3])
    geometry = {"width": _NVIDIA_TABLE_WIDTH, "period_columns": _NVIDIA_PERIOD_COLUMNS}
    amounts = _amounts(rows[3], "Revenue", count, dollars=True, **geometry)
    costs = _amounts(rows[4], "Cost of revenue", count, dollars=False, **geometry)
    profits = _amounts(rows[5], "Gross profit", count, dollars=False, **geometry)
    if any(revenue - cost != profit for revenue, cost, profit in zip(amounts, costs, profits)):
        raise _UnprovedHeadline("NVIDIA's reported revenue, cost and gross profit do not reconcile.")
    current, prior = _quarter_pair(ends, amounts, current_index=0)
    return label, current, prior, "USD" if units["usd"] is not None else None


_PER_SHARE_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,4})\.[0-9]{2}\Z", re.ASCII)


def _confirmed_eps(ends, diluted, net_millions, diluted_shares, currency, *, current_index, shares_per_million=1):
    # Allow half a displayed unit for both net income and shares, and half a cent for EPS.
    for eps, net, shares in zip(diluted, net_millions, diluted_shares):
        bound = shares * Decimal("0.005") + Decimal(shares_per_million) / 2 + eps / 2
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
        _, ends, count = _nvidia_periods(*rows[:3])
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
    labels = {"Diluted net income per share", "Diluted net income per common share"}
    matches = [i for i, row in enumerate(rows) if row.cells.get((0, 3)) in labels]
    if len(matches) != 1 or not 2 <= matches[0] < len(rows) - 2:
        return None
    i = matches[0]
    suffix = "common share" if rows[i].cells[(0, 3)].endswith("common share") else "share"
    net_label = "Net income available to common stockholders" if suffix == "common share" else "Net income"
    try:
        _, ends, count = _quarter_headers(rows[0], rows[1], apple=False)
        net = _amounts(rows[i - 2], net_label, count, dollars=True)
        _amounts(rows[i - 1], f"Basic net income per {suffix}", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        diluted = _amounts(rows[i], f"Diluted net income per {suffix}", count, dollars=True, number_pattern=_PER_SHARE_AMOUNT)
        _amounts(rows[i + 1], f"Number of shares used in basic net income per {suffix} calculation", count, dollars=False)
        shares = _amounts(rows[i + 2], f"Number of shares used in diluted net income per {suffix} calculation", count, dollars=False)
    except _UnprovedHeadline:
        return None
    # The receipt contains only the two standalone quarter columns.
    return _confirmed_eps(ends, diluted[:2], net[:2], shares[:2], currency, current_index=1)


def extract_earnings_headline(source: IndexedDocument, response: FetchResponse, *, retrieved_at: str) -> EarningsHeadline | None:
    """Read immutable captured SEC bytes. Return None when any proof is absent."""
    try:
        html = _check_exhibit(source, response, retrieved_at)
        issuer, heading, metric_label = _STATEMENTS[source.filing.cik]
        nvidia = source.filing.cik == _NVIDIA
        parser = _StatementParser(issuer, heading, width=_NVIDIA_TABLE_WIDTH if nvidia else _TABLE_WIDTH,
                                  separate_audit_label=nvidia)
        parser.feed(html)
        parser.close()
        _reject_block_page(html, parser.visible_text())
        if nvidia:
            label, current, prior, currency = _extract_nvidia_table(parser)
        else:
            label, current, prior, currency = _extract_table(parser, apple=source.filing.cik == _APPLE, metric_label=metric_label)
        filed = _stamp(source.filing.published_at, allow_date=True).date()
        if not 0 <= (filed - current.period_end).days <= 90:
            return None
        eps_reader = {_APPLE: _apple_diluted_eps, _ALPHABET: _alphabet_diluted_eps, _NVIDIA: _nvidia_diluted_eps}[source.filing.cik]
        eps = eps_reader(parser, currency)
        return EarningsHeadline(source, retrieved_at, sha256(response.body).hexdigest(), metric_label,
                                label, current, prior, 1_000_000, currency, parser.unit_label, eps)
    except ValueError:
        return None


def earnings_figures(report: EarningsHeadline) -> dict:
    """Encode the same reported figures for the filing monitor and earnings history."""
    identity = {"exhibit_url": report.source.source_url, "source_sha256": report.raw_sha256,
                "retrieved_at": report.retrieved_at, "currency": report.currency}
    revenue = {"schema_version": "sec-earnings-revenue-v1", **identity}
    for label, point in (("current", report.current), ("prior", report.prior)):
        revenue[label] = {"period_end": point.period_end.isoformat(), "amount_millions": format(point.amount, "f")}
    figures = {"revenue": revenue}
    if report.diluted_eps is not None:
        eps = report.diluted_eps
        encoded = {"schema_version": "sec-earnings-diluted-eps-v1", **identity,
                   "currency": eps.currency, "unit_label": eps.unit_label}
        for label, point in (("current", eps.current), ("prior", eps.prior)):
            encoded[label] = {"period_end": point.period_end.isoformat(), "amount_per_share": format(point.amount, "f")}
        figures["eps"] = encoded
    return figures
