"""Extract audited annual revenue from an exact ANT final SEC prospectus.

Design: docs/design/data-sources.md
"""
from dataclasses import dataclass
from datetime import date
from decimal import Decimal, localcontext
from hashlib import sha256
import re

from .disclosure_check import _strict_window
from .documents import (
    MAX_DOCUMENT_BYTES, MAX_NORMALIZED_CHARACTERS, DocumentClient, FetchResponse,
    _VisibleTextParser, _decode_html, _reject_block_page, validate_filing_url,
)
from .research_api import COMPANY_BY_SYMBOL, ResearchError, SubmissionsSnapshot
from .source_documents import FilingIdentity, _stamp
from .source_selection import select_recent


_COMPANY = COMPANY_BY_SYMBOL["ANT"]
_HEADING = ("anthropic, pbc consolidated statements of operations "
            "(in millions, except share amounts which are in thousands, and per share data)")
_QUARTERLY_HEADING = "quarterly consolidated statements of operations"
_TABLE_TAGS = {"table", "tbody", "thead", "tfoot", "tr", "td", "th"}
_AUDITOR_HEADING = "report of independent registered public accounting firm"
_AUDIT = re.compile(r"opinion on the financial statements (.{1,2000}?) basis for opinion")
_USD_WITNESS = "report our results of operations and revenue in u.s. dollars"
_AMOUNT = re.compile(r"\$?([1-9][0-9]{0,2}(?:,[0-9]{3}){0,5})\Z", re.ASCII)
_CURRENT_YEAR, _PRIOR_YEAR = 2025, 2024
_QUARTERLY_AUDIT_NOTICE = "unaudited quarterly consolidated statements of operations data for each of the quarterly periods indicated"
_QUARTERLY_DATES = (
    ("march 31,2025", date(2025, 1, 1), date(2025, 3, 31)),
    ("june 30,2025", date(2025, 4, 1), date(2025, 6, 30)),
    ("september 30,2025", date(2025, 7, 1), date(2025, 9, 30)),
    ("december 31,2025", date(2025, 10, 1), date(2025, 12, 31)),
    ("march 31,2026", date(2026, 1, 1), date(2026, 3, 31)),
    ("june 30,2026", date(2026, 4, 1), date(2026, 6, 30)),
    ("september 30,2026", date(2026, 7, 1), date(2026, 9, 30)),
)
_QUARTERLY_LINES = {
    "revenue": "revenue",
    "compute and infrastructure": "compute_and_infrastructure",
    "total operating expenses": "operating_expenses",
    "operating income (loss)": "operating_income",
    "change in fair value of convertible notes, derivative liabilities, and safes": "convertible_fair_value_change",
    "total other income (expense), net": "other_income_expense",
    "provision for income taxes": "income_tax",
    "net loss": "net_income",
}
_SIGNED_MILLIONS = re.compile(r"(0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,2})\Z", re.ASCII)


class ANTProspectusError(ValueError):
    """The exact final prospectus does not support this annual comparison."""


@dataclass(frozen=True)
class AnnualRevenue:
    """One fiscal year's revenue as printed in the prospectus, in millions of USD."""
    period_start: date
    period_end: date
    reported_millions: Decimal

    @property
    def value_usd(self):
        """Revenue in whole USD (printed millions times 1,000,000)."""
        return Decimal(int(self.reported_millions) * 1_000_000)


@dataclass(frozen=True)
class ANTAnnualComparison:
    """Current versus prior fiscal-year revenue from the ANT final prospectus, with source receipt."""
    filing: FilingIdentity
    filed_at: date
    retrieved_at: str
    raw_sha256: str
    current: AnnualRevenue
    prior: AnnualRevenue
    currency: str = "USD"
    accounting_basis: str = "US GAAP"
    scope: str = "consolidated"

    @property
    def source_url(self):
        return self.filing.document_url(self.filing.primary_filename)

    @property
    def percent_change(self):
        """Year-over-year revenue change in percent, computed from the printed figures."""
        with localcontext() as context:
            context.prec = 40
            return (self.current.reported_millions / self.prior.reported_millions - 1) * 100


def _compact(text):
    return " ".join(text.casefold().split())


class _OperationsTable(_VisibleTextParser):
    """Preserve visible cell coordinates for the one operations statement."""
    def __init__(self, heading=_HEADING):
        super().__init__()
        self.heading = heading
        self.rows = None
        self.statement = None
        self.row = None
        self.width = 0
        self.cell = None
        self.span = 0

    def handle_starttag(self, tag, attrs):
        super().handle_starttag(tag, attrs)
        if self.hidden:
            if self.rows is not None and tag in _TABLE_TAGS:
                raise ANTProspectusError("Hidden cells cannot establish statement coordinates.")
            return
        if tag == "table":
            if self.rows is not None:
                raise ANTProspectusError("The operations statement has a nested table.")
            if _compact("".join(self.parts[-80:])[-2048:]).endswith(self.heading):
                if self.statement is not None:
                    raise ANTProspectusError("The prospectus has competing operations statements.")
                self.rows = []
        elif self.rows is not None and tag == "tr":
            if self.row is not None or len(self.rows) >= 64:
                raise ANTProspectusError("The operations statement has ambiguous or oversized rows.")
            self.row, self.width = [], 0
        elif self.rows is not None and tag in ("td", "th"):
            spans = [(key, value) for key, value in attrs if key in ("colspan", "rowspan")]
            attributes = dict(spans)
            width = attributes.get("colspan", "1")
            if (self.row is None or self.cell is not None
                    or len(spans) != len(attributes) or attributes.get("rowspan", "1") != "1"
                    or not isinstance(width, str) or not re.fullmatch(r"[1-9][0-9]?", width, re.ASCII)
                    or self.width + int(width) > 48):
                raise ANTProspectusError("The operations statement cell geometry is unsupported.")
            self.cell, self.span = [], int(width)

    def handle_data(self, text):
        super().handle_data(text)
        if self.cell is not None and not self.hidden:
            self.cell.append(text)

    def handle_endtag(self, tag):
        if self.rows is not None and not self.hidden:
            if tag in ("td", "th"):
                if self.cell is None or self.row is None:
                    raise ANTProspectusError("The operations statement has an unmatched cell.")
                word = _compact("".join(self.cell))
                end = self.width + self.span
                if word:
                    self.row.append((self.width, end, word))
                self.width, self.cell = end, None
            elif tag == "tr":
                if self.row is None or self.cell is not None or self.width == 0:
                    raise ANTProspectusError("The operations statement has an incomplete row.")
                if self.row:
                    self.rows.append((self.width, tuple(self.row)))
                self.row = None
            elif tag == "table":
                if self.row is not None or self.cell is not None:
                    raise ANTProspectusError("The operations statement table is incomplete.")
                self.statement, self.rows = tuple(self.rows), None
        super().handle_endtag(tag)


def _audit_periods(before_statement):
    years = []
    for match in _AUDIT.finditer(before_statement):
        heading = before_statement.rfind(_AUDITOR_HEADING, max(0, match.start() - 500), match.start())
        opinion = match[1]
        if heading == -1:
            continue
        if not all(phrase in opinion for phrase in (
            "have audited", "anthropic, pbc", "consolidated statement", "operations",
            "in our opinion", "present fairly",
        )) or "unaudited" in opinion:
            continue
        if all(phrase in opinion for phrase in (
            "december 31, 2025", "for the year then ended", "u.s. generally accepted accounting principles",
        )):
            years.append(_CURRENT_YEAR)
        if all(phrase in opinion for phrase in (
            "for each of the years ended december 31, 2024 and 2023",
            "accounting principles generally accepted in the united states of america",
        )):
            years.append(_PRIOR_YEAR)
    if sorted(years) != [_PRIOR_YEAR, _CURRENT_YEAR]:
        raise ANTProspectusError("Both annual U.S. GAAP audit scopes must be explicit.")


def _reported_pair(rows):
    revenue = [i for i, (_, row) in enumerate(rows) if row[0][2] == "revenue"]
    if revenue != [3] or len({width for width, _ in rows[:4]}) != 1:
        raise ANTProspectusError("The prospectus has no unique aligned annual revenue row.")
    groups, years, coverage, amounts = (row for _, row in rows[:4])
    if ([text.rstrip(",") for _, _, text in groups] != ["year ended december 31", "nine months ended september 30"]
            or [text for _, _, text in years] != ["2023", "2024", "2025", "2025", "2026"]
            or amounts[0] != (0, 1, "revenue")
            or [cell[:2] for cell in amounts[1:]] != [cell[:2] for cell in years]):
        raise ANTProspectusError("Annual and unaudited interim columns could not be distinguished.")
    interim_start, interim_end, _ = groups[1]
    if coverage != ((interim_start, interim_end, "(unaudited)"),):
        raise ANTProspectusError("The unaudited label must apply to the exact interim columns.")
    for group_index, columns in enumerate((years[:3], years[3:])):
        left, right, _ = groups[group_index]
        if any(not left <= start < end <= right or end - start != 1 for start, end, _ in columns):
            raise ANTProspectusError("A fiscal year does not belong to its matched period header.")
    values = []
    for _, _, amount in amounts[1:]:
        match = _AMOUNT.fullmatch(amount)
        if match is None:
            raise ANTProspectusError("A reported revenue cell has unsupported precision or formatting.")
        values.append(Decimal(match[1].replace(",", "")))
    return values[2], values[1]


def _statement(response, heading):
    html = _decode_html(response.body, response.content_type)
    parser = _OperationsTable(heading)
    parser.feed(html)
    parser.close()
    text = parser.visible_text()
    _reject_block_page(html, text)
    if not 0 < len(text) <= MAX_NORMALIZED_CHARACTERS or parser.statement is None or parser.rows is not None:
        raise ANTProspectusError("The bounded final prospectus has no complete operations statement.")
    compact = _compact(text)
    cover = compact[:3000]
    if "filed pursuant to rule 424(b)(4)" not in cover or "subject to completion" in cover:
        raise ANTProspectusError("The source does not establish a final Rule 424(b)(4) prospectus.")
    return compact, parser.statement


def _annual_values(response):
    compact, statement = _statement(response, _HEADING)
    before, _, _ = compact.partition(_HEADING)
    if _USD_WITNESS not in before:
        raise ANTProspectusError("The prospectus does not establish a U.S. dollar reporting currency.")
    _audit_periods(before)
    return _reported_pair(statement)


def _millions(cell):
    cell = cell.removeprefix("$")
    if cell == "—":
        return 0
    negative = cell.startswith("(") and cell.endswith(")")
    digits = cell[1:-1] if negative else cell
    if not _SIGNED_MILLIONS.fullmatch(digits):
        raise ANTProspectusError("A quarterly cell has unsupported precision or formatting.")
    return (-1 if negative else 1) * int(digits.replace(",", "")) * 1_000_000


def validate_quarter_amounts(metrics):
    """True if quarterly line items are whole millions and add up (revenue minus expenses, through net income)."""
    return (set(metrics) == set(_QUARTERLY_LINES.values())
            and all(type(value) is int and abs(value) <= 999_999_999_000_000 and value % 1_000_000 == 0 for value in metrics.values())
            and 0 < metrics["revenue"] and 0 <= metrics["compute_and_infrastructure"] <= metrics["operating_expenses"]
            and 0 <= metrics["income_tax"] and metrics["net_income"] < 0
            and metrics["revenue"] - metrics["operating_expenses"] == metrics["operating_income"]
            and metrics["operating_income"] + metrics["other_income_expense"] - metrics["income_tax"] == metrics["net_income"])


def _quarterly_values(response):
    text, statement = _statement(response, _QUARTERLY_HEADING)
    audit = text.find(_QUARTERLY_AUDIT_NOTICE)
    heading = text.find(_QUARTERLY_HEADING + " three months ended", max(audit, 0))
    if (_USD_WITNESS not in text or audit < 0 or not audit < heading < audit + 2_000
            or set(width for width, _ in statement) != {14} or len(statement) < 10):
        raise ANTProspectusError("USD and an explicit unaudited quarter table must be established.")
    (_, periods), (_, headings), *rows = statement
    coordinates = ((0, 1), *((index, index + 1) for index in range(1, 14, 2)))
    if (periods != ((1, 14, "three months ended"),) or tuple(cell[:2] for cell in headings) != coordinates
            or headings[0][2] != "(in millions)"
            or tuple(cell[2].replace(", ", ",") for cell in headings[1:]) != tuple(label for label, _, _ in _QUARTERLY_DATES)):
        raise ANTProspectusError("The exact standalone quarter dates and table units could not be established.")
    columns = {}
    for _, row in rows:
        key = _QUARTERLY_LINES.get(row[0][2])
        if key is None:
            continue
        if key in columns or tuple(cell[:2] for cell in row) != coordinates:
            raise ANTProspectusError("Quarterly statement operands are duplicated or misaligned.")
        columns[key] = tuple(_millions(cell[2]) for cell in row[1:])
    financials = []
    for index, (_, start, end) in enumerate(_QUARTERLY_DATES):
        metrics = {name: column[index] for name, column in columns.items()}
        if not validate_quarter_amounts(metrics):
            raise ANTProspectusError("The standalone quarter amounts do not reconcile.")
        financials.append({"period_start": start.isoformat(), "period_end": end.isoformat(),
                           **{key: str(amount) for key, amount in metrics.items()}})
    return financials


def _filing(snapshot, filing_id):
    if (not isinstance(snapshot, SubmissionsSnapshot) or snapshot.acquisition not in {"network", "cached_snapshot"}
            or not isinstance(snapshot.payload, dict) or "cik" not in snapshot.payload):
        raise ANTProspectusError("An issuer-verified snapshot of official SEC submissions is required.")
    _strict_window("ANT", snapshot)
    item, = select_recent("ANT", snapshot.payload, snapshot.retrieved_at, filing_ids=(filing_id,))["items"]
    if item["sources"][0]["excerpt"] != "424B4":
        raise ANTProspectusError("Only the final Rule 424(b)(4) primary prospectus is supported.")
    source_url = validate_filing_url(item["filing_url"])
    parent = FilingIdentity(_COMPANY["cik"], filing_id.rsplit(":", 1)[-1], "424B4",
                            source_url.rsplit("/", 1)[-1], item["published_at"])
    filed_at = date.fromisoformat(item["sources"][1]["excerpt"])
    if (source_url != parent.document_url(parent.primary_filename)
            or not date(_CURRENT_YEAR, 12, 31) < filed_at <= _stamp(snapshot.retrieved_at).date()):
        raise ANTProspectusError("The final prospectus URL or filing date conflicts with SEC metadata.")
    return parent, filed_at


def _validate_response(filing, metadata_at, response, retrieved_at):
    if (not isinstance(response, FetchResponse) or type(response.status) is not int or response.status != 200
            or response.final_url != filing.document_url(filing.primary_filename)
            or type(response.body) is not bytes or not 0 < len(response.body) <= MAX_DOCUMENT_BYTES
            or not isinstance(response.content_type, str) or not isinstance(response.content_encoding, str)
            or response.content_encoding.strip().lower() not in {"", "identity"}
            or _stamp(retrieved_at) < _stamp(metadata_at)):
        raise ANTProspectusError("The verified primary response or acquisition clock could not be established.")


def _comparison(filing, filed_at, metadata_at, response, retrieved_at):
    _validate_response(filing, metadata_at, response, retrieved_at)
    amounts = _annual_values(response)
    current, prior = (AnnualRevenue(date(year, 1, 1), date(year, 12, 31), value)
                      for year, value in zip((_CURRENT_YEAR, _PRIOR_YEAR), amounts))
    return ANTAnnualComparison(filing, filed_at, retrieved_at, sha256(response.body).hexdigest(), current, prior)


def extract_ant_quarterly_financials(snapshot, *, filing_id, response, retrieved_at):
    """Verify original unaudited earnings rows independently from the audited annual export."""
    try:
        filing, filed = _filing(snapshot, filing_id)
        _validate_response(filing, snapshot.retrieved_at, response, retrieved_at)
        return {"accession": filing.accession, "original_url": filing.document_url(filing.primary_filename),
                "filed_at": filed.isoformat(), "retrieved_at": retrieved_at, "source_sha256": sha256(response.body).hexdigest(),
                "currency": "USD", "accounting_basis": "US GAAP", "scope": "consolidated",
                "audit_status": "unaudited", "quarterly": _quarterly_values(response)}
    except ANTProspectusError:
        raise
    except (ResearchError, ValueError, RecursionError) as exc:
        raise ANTProspectusError("The original standalone quarterly statements could not be verified.") from exc


def extract_ant_annual_revenue(snapshot: SubmissionsSnapshot, *, filing_id: str, response: FetchResponse,
                               retrieved_at: str) -> ANTAnnualComparison:
    """Replay a bounded, previously acquired primary response against official metadata."""
    try:
        filing, filed_at = _filing(snapshot, filing_id)
        return _comparison(filing, filed_at, snapshot.retrieved_at, response, retrieved_at)
    except ANTProspectusError:
        raise
    except (ResearchError, ValueError, RecursionError) as exc:
        raise ANTProspectusError("The SEC annual revenue evidence could not be verified.") from exc


def acquire_ant_annual_revenue(snapshot: SubmissionsSnapshot, *, filing_id: str,
                               document_client: DocumentClient) -> ANTAnnualComparison:
    """Read only the exact primary prospectus selected in the SEC snapshot."""
    if not isinstance(document_client, DocumentClient):
        raise ANTProspectusError("A configured SEC document client is required.")
    try:
        filing, filed_at = _filing(snapshot, filing_id)
        response, retrieved_at = document_client._acquire(
            filing.document_url(filing.primary_filename), published_at=filing.published_at,
        )
        return _comparison(filing, filed_at, snapshot.retrieved_at, response, retrieved_at)
    except ANTProspectusError:
        raise
    except (ResearchError, ValueError, RecursionError) as exc:
        raise ANTProspectusError("The SEC annual revenue evidence could not be verified.") from exc
