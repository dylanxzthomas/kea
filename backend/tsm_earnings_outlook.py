"""Read TSMC's quarterly results and outlook from the original EX-99.1.

Design: docs/design/data-sources.md
"""
from dataclasses import dataclass
from datetime import date
from decimal import Decimal
from hashlib import sha256
import re

from .documents import FetchResponse, _VisibleTextParser, _reject_block_page
from .earnings_headline import _exhibit_html
from .source_documents import MAX_INDEX_BYTES, ExhibitSelection, FilingIdentity, _stamp, bind_exhibit


_ORDINAL = ("first", "second", "third", "fourth")
_NUMBER = r"([0-9]{1,3}(?:\.[0-9]{1,2})?)"
_REVENUE = re.compile(r"In US dollars, (first|second|third|fourth) quarter revenue was \$" + _NUMBER + r" billion[,\.]")
_MARGINS = re.compile(r"Gross margin for the quarter was " + _NUMBER + r"%, operating margin was " + _NUMBER + r"%,")
_ISSUED = re.compile(r"management expects the overall performance for (first|second|third|fourth) quarter ([0-9]{4}) to be as follows:")
_FORWARD_REVENUE = re.compile(r"Revenue is expected to be between US\$" + _NUMBER + r" billion and US\$" + _NUMBER + r" billion;")
_FORWARD_GROSS = re.compile(r"Gross profit margin is expected to be between " + _NUMBER + r"% and " + _NUMBER + r"%;")
_FORWARD_OPERATING = re.compile(r"Operating profit margin is expected to be between " + _NUMBER + r"% and " + _NUMBER + r"%\.")
_FX = re.compile(r"exchange rate assumption of 1 US dollar to " + _NUMBER + r" NT dollars,")
MAX_EXHIBIT_BYTES = 96_000


@dataclass(frozen=True)
class Release:
    """A known TSMC quarterly earnings release: its 6-K filing and the EX-99.1 exhibit to read."""
    period_end: str
    fiscal_quarter: int
    filing: FilingIdentity
    selection: ExhibitSelection

    @property
    def source_url(self):
        """SEC archive URL of the release exhibit."""
        return self.filing.document_url(self.selection.filename)


TSM_EARNINGS_RELEASES = {
    "tsm-earnings-2025-q4": Release("2025-12-31", 4,
        FilingIdentity("0001046179", "0001046179-26-000008", "6-K", "tsm-20260115x6k.htm", "2026-01-15"),
        ExhibitSelection("a4q25e_withguidancexfinal.htm", 2)),
    "tsm-earnings-2026-q1": Release("2026-03-31", 1,
        FilingIdentity("0001046179", "0001046179-26-000199", "6-K", "tsm-20260416x6k.htm", "2026-04-16"),
        ExhibitSelection("a1q26e_withguidancexfinal.htm", 2)),
    "tsm-earnings-2026-q2": Release("2026-06-30", 2,
        FilingIdentity("0001046179", "0001046179-26-000451", "6-K", "tsm-20260716x6k.htm", "2026-07-16"),
        ExhibitSelection("a2q26e_withguidancexfinal.htm", 2)),
    "tsm-earnings-2026-q3": Release("2026-09-30", 3,
        FilingIdentity("0001046179", "0001046179-26-000726", "6-K", "tsm-20261015x6k.htm", "2026-10-15"),
        ExhibitSelection("a3q26e_withguidancexfinal.htm", 2)),
}


def _one(pattern, text):
    matches = tuple(pattern.finditer(text))
    if len(matches) != 1:
        raise ValueError("The original earnings release must establish one value for this field.")
    return matches[0]


def acquire_tsm_earnings(slot, documents):
    """Fetch the filing index, bind the expected exhibit, then fetch the exhibit for one release slot."""
    release = TSM_EARNINGS_RELEASES[slot]
    filing = release.filing
    index, read_at = documents._acquire(filing.index_url, published_at=filing.published_at, max_bytes=MAX_INDEX_BYTES)
    exhibit = bind_exhibit(index.body, index_url=index.final_url, retrieved_at=read_at, content_type=index.content_type,
                           filing=filing, selection=release.selection)
    return documents._acquire(exhibit.source_url, published_at=filing.published_at, max_bytes=MAX_EXHIBIT_BYTES)


def extract_tsm_earnings(slot, response: FetchResponse, *, retrieved_at):
    """Read reported results and next-quarter guidance from a TSMC EX-99.1 response.

    The text must name the exact quarter, the TIFRS consolidated basis and
    NYSE: TSM; every value is range-checked. Returns a
    sec-tsm-quarterly-earnings-v1 dict; raises ValueError on any mismatch.
    """
    release = TSM_EARNINGS_RELEASES[slot]
    filed = _stamp(release.filing.published_at, allow_date=True)
    if (response.status != 200 or response.final_url != release.source_url or not 0 < len(response.body) <= MAX_EXHIBIT_BYTES
            or _stamp(retrieved_at) < filed):
        raise ValueError("TSMC results require a bounded capture of the exact original SEC exhibit.")
    html = _exhibit_html(response, release.selection.sequence, release.selection.filename)
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    text = parser.visible_text()
    _reject_block_page(html, text)
    actual_basis = "TIFRS on a consolidated basis."
    period = date.fromisoformat(release.period_end)
    period_label = f"for the {_ORDINAL[release.fiscal_quarter - 1]} quarter ended {period:%B} {period.day}, {period.year}."
    if (text.count(period_label) != 1 or text.count(actual_basis) != 1 or "NYSE: TSM" not in text):
        raise ValueError("The release must establish the reported issuer, period and accounting basis.")
    revenue = _one(_REVENUE, text)
    margins = _one(_MARGINS, text)
    anchor = _one(_ISSUED, text)
    year, quarter = int(anchor[2]), _ORDINAL.index(anchor[1]) + 1
    next_quarter = (period.year, release.fiscal_quarter + 1) if release.fiscal_quarter < 4 else (period.year + 1, 1)
    if (revenue[1] != _ORDINAL[release.fiscal_quarter - 1] or not revenue.start() < margins.start() < anchor.start()
            or (year, quarter) != next_quarter):
        raise ValueError("The reported results and forward outlook must have consecutive quarters.")
    # The report prints all four guidance measures adjacent to the period label.
    guidance = text[anchor.end():anchor.end() + 560]
    lower, upper = _one(_FORWARD_REVENUE, guidance).groups()
    gross_low, gross_high = _one(_FORWARD_GROSS, guidance).groups()
    op_low, op_high = _one(_FORWARD_OPERATING, guidance).groups()
    exchange_rate = _one(_FX, guidance)[1]
    if (not 0 < Decimal(lower) <= Decimal(upper) or not Decimal(revenue[2]) > 0
            or not 0 < Decimal(gross_low) <= Decimal(gross_high) <= 100
            or not 0 < Decimal(op_low) <= Decimal(op_high) <= 100
            or not all(0 < Decimal(value) <= 100 for value in margins.groups())
            or not 0 < Decimal(exchange_rate) <= 100):
        raise ValueError("A reported measure is outside its supported range.")
    return {
        "schema_version": "sec-tsm-quarterly-earnings-v1", "fiscal_year": period.year, "fiscal_quarter": release.fiscal_quarter,
        "period_end": release.period_end, "filed_at": release.filing.published_at, "source_url": release.source_url,
        "retrieved_at": retrieved_at, "source_sha256": sha256(response.body).hexdigest(), "currency": "USD",
        "accounting_basis": "TIFRS", "revenue_billions": revenue[2], "gross_margin_percent": margins[1],
        "operating_margin_percent": margins[2],
        "outlook": {"fiscal_year": year, "fiscal_quarter": quarter, "revenue_low_billions": lower, "revenue_high_billions": upper,
                    "gross_margin_low": gross_low, "gross_margin_high": gross_high, "operating_margin_low": op_low,
                    "operating_margin_high": op_high, "twd_per_usd": exchange_rate},
    }
