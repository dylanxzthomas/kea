"""Verified standalone Spotify financial results from its original SEC Forms 6-K.

Design: docs/design/data-sources.md
"""

from datetime import date
from decimal import Decimal
from hashlib import sha256
import json
import re

from .documents import FetchResponse, _VisibleTextParser, _reject_block_page
from .earnings_headline import _exhibit_html
from .source_documents import FilingIdentity, _stamp


SPOTIFY_LISTING = "0001639920:SPOT:NYSE"
MAX_STATEMENT_BYTES = 8_000_000
_MONTHS = {
    "0331": ("March 31", "0101", None),
    "0630": ("June 30", "0401", "Six"),
    "0930": ("September 30", "0701", "Nine"),
}
_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3}){0,3})", re.ASCII)
_PER_SHARE = re.compile(r"(?:0|[1-9][0-9]{0,3})\.[0-9]{2}", re.ASCII)
_METRICS = {
    "revenue": ("Revenue", "EUR"),
    "gross_profit": ("Gross profit", "EUR"),
    "operating_income": ("Operating income", "EUR"),
    "net_income": ("Net income", "EUR"),
    "diluted_eps": ("Diluted EPS", "EUR/shares"),
}


def read_spotify_interim(filing, response, *, retrieved_at):
    """Bind columns to the actual 6-K period, retain the prior-year quarter, and discard YTD."""
    year, suffix, published, url, rows = _validated_source(filing, response, retrieved_at)
    amounts, start_suffix = _standalone_columns(rows, year, suffix)
    digest = sha256(response.body).hexdigest()
    result = {}
    for metric, values in amounts.items():
        result[metric] = [
            {"value": format(value if metric == "diluted_eps" else value * 1_000_000, "f"),
             "period_start": f"{period_year}-{start_suffix[:2]}-{start_suffix[2:]}",
             "period_end": f"{period_year}-{suffix[:2]}-{suffix[2:]}",
             "form": "6-K", "filed_at": published.date().isoformat(), "accession": filing.accession,
             "filing_url": url, "source_sha256": digest, "source_retrieved_at": retrieved_at}
            for period_year, value in zip((year, year - 1), values)
        ]
    return result


def _validated_source(filing, response, retrieved_at):
    if not isinstance(filing, FilingIdentity) or filing.cik != SPOTIFY_LISTING.split(":")[0] or filing.form != "6-K":
        raise ValueError("An exact Spotify interim filing is required.")
    filename = filing.primary_filename
    name = re.fullmatch(r"spot-([0-9]{4})(0331|0630|0930)x6xk\.htm", filename)
    if name is None:
        raise ValueError("The original filing name must identify a supported fiscal quarter.")
    year, suffix = int(name[1]), name[2]
    end = date.fromisoformat(f"{year}-{suffix[:2]}-{suffix[2:]}")
    published = _stamp(filing.published_at, allow_date=True)
    if not 0 <= (published.date() - end).days <= 90 or _stamp(retrieved_at) < published:
        raise ValueError("The source dates cannot establish the selected fiscal quarter.")
    url = filing.document_url(filename)
    if (not isinstance(response, FetchResponse) or response.status != 200 or response.final_url != url
            or response.content_encoding != "identity" or type(response.body) is not bytes
            or not 0 < len(response.body) <= MAX_STATEMENT_BYTES):
        raise ValueError("A bounded copy of the original Spotify statement is required.")
    html = _exhibit_html(response, 1, filename, document_type="6-K")
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    visible = parser.visible_text()
    _reject_block_page(html, visible)
    rows = [" ".join(line.split()) for line in visible.splitlines() if line.strip()]
    if not any("Spotify Technology S.A." in row and "in accordance with IAS 34 Interim Financial Reporting" in row
               and "presented in millions of Euros" in row for row in rows):
        raise ValueError("The original filing must establish the reporting basis and currency.")
    return year, suffix, published, url, rows


def read_spotify_segment_mix(filing, response, *, retrieved_at):
    """Bind the segment note and its restated prior year to the consolidated statement."""
    year, suffix, published, url, rows = _validated_source(filing, response, retrieved_at)
    amounts, start = _standalone_columns(rows, year, suffix)
    month_day, _, cumulative = _MONTHS[suffix]
    column_count = 2 if cumulative is None else 4
    header = ("Key financial performance measures of the segments including revenue, cost of revenue, and gross profit, are as follows:",
              f"Three months ended {month_day}," + (f" {cumulative} months ended {month_day}," if cumulative else ""),
              " ".join([f"{year} {year - 1}"] * (column_count // 2)), "(in € millions)")
    matches = [i + len(header) for i in range(len(rows)) if tuple(rows[i:i + len(header)]) == header]
    if len(matches) != 1:
        raise ValueError("The Spotify segments need a unique standalone period heading.")
    table = rows[matches[0]:matches[0] + 13]
    if (len(table) != 13 or table[0:12:4] != ["Premium", "Ad-Supported", "Consolidated"]
            or "Prior period amounts have been reclassified to conform to current period presentation." not in table[12]):
        raise ValueError("The same-basis Spotify segments and prior-year reclassification must be explicit.")
    parts = {
        key: tuple(_values(table[i], label, column_count) for i, label in enumerate(
            ("Revenue", "Cost of revenue", "Gross profit"), start=base))
        for key, base in (("premium", 1), ("ad_supported", 5), ("total", 9))
    }
    premium, advertising, total = parts.values()
    if (any(p + a != t for p_component, a_component, t_component in zip(premium, advertising, total, strict=True)
            for p, a, t in zip(p_component, a_component, t_component, strict=True))
            or any(r - c != g for table in parts.values() for r, c, g in zip(*table, strict=True))
            or total[0][:2] != amounts["revenue"] or total[2][:2] != amounts["gross_profit"]):
        raise ValueError("The Spotify breakdown must reconcile against the original consolidated statement.")
    periods = [
        {"fiscal_year": y, "period_start": f"{y}-{start[:2]}-{start[2:]}", "period_end": f"{y}-{suffix[:2]}-{suffix[2:]}",
         "total": str(int(total[0][i] * 1_000_000)),
         "components": {"premium": str(int(premium[0][i] * 1_000_000)), "ad_supported": str(int(advertising[0][i] * 1_000_000))}}
        for i, y in enumerate((year, year - 1))
    ]
    return {"kind": "spotify_segments", "unit": "EUR", "source_url": url, "accession": filing.accession,
            "filed_at": published.date().isoformat(), "retrieved_at": retrieved_at, "source_sha256": sha256(response.body).hexdigest(),
            "periods": periods, "fiscal_quarter": int(suffix[:2]) // 3}


def _standalone_columns(rows, year, suffix):
    dates, start, cumulative = _MONTHS[suffix]
    columns = 2 if cumulative is None else 4
    heading = ("Interim condensed consolidated statement of operations", "(Unaudited)",
               "(in € millions, except share and per share data)",
               f"Three months ended {dates}," + (f" {cumulative} months ended {dates}," if cumulative else ""),
               "Note " + " ".join([f"{year} {year - 1}"] * (columns // 2)))
    starts = [i + len(heading) for i in range(len(rows)) if tuple(rows[i:i + len(heading)]) == heading]
    if len(starts) != 1:
        raise ValueError("One statement must explicitly name the standalone and cumulative columns.")
    section = rows[starts[0]:starts[0] + 18]
    if len(section) != 18 or section[-1] != "Weighted-average ordinary shares outstanding":
        raise ValueError("The statement is missing the per-share section boundary.")
    revenue = _values(section[0], "Revenue 20", columns)
    costs = _values(section[1], "Cost of revenue", columns)
    gross = _values(section[2], "Gross profit", columns)
    expenses = tuple(_values(row, label, columns) for row, label in zip(section[3:6],
                     ("Research and development", "Sales and marketing", "General and administrative")))
    operating = _values(section[7], "Operating income", columns)
    pretax = _values(section[11], "Income before tax", columns)
    tax_label = "Income tax expense/(benefit) 5" if section[12].startswith("Income tax expense/(benefit)") else "Income tax expense 5"
    tax = _values(section[12], tax_label, columns)
    net_label = ("Net income/(loss) attributable to owners of the parent" if section[13].startswith("Net income/(loss)")
                 else "Net income attributable to owners of the parent")
    net = _values(section[13], net_label, columns)
    if section[14] not in {"Earnings per share attributable to owners of the parent",
                           "Earnings/(loss) per share attributable to owners of the parent"}:
        raise ValueError("The diluted earnings must come from the stated per-share section.")
    eps = _values(section[16], "Diluted 6", columns, pattern=_PER_SHARE)
    if (any(value <= 0 for value in revenue) or any(value < 0 for value in costs)
            or tuple(a - b for a, b in zip(revenue, costs)) != gross
            or tuple(a - sum(items) for a, *items in zip(gross, *expenses)) != operating
            or tuple(a - b for a, b in zip(pretax, tax)) != net):
        raise ValueError("The independent rows do not reconcile in the original statement columns.")
    return {"revenue": revenue[:2], "gross_profit": gross[:2], "operating_income": operating[:2],
            "net_income": net[:2], "diluted_eps": eps[:2]}, start


def _values(row, label, columns, *, pattern=_AMOUNT):
    prefix = label + " "
    cells = row.removeprefix(prefix).split(" ")
    if not row.startswith(prefix) or len(cells) != columns:
        raise ValueError("An original financial row has an unexpected label or number of columns.")
    values = []
    for cell in cells:
        negative = cell.startswith("(") and cell.endswith(")")
        magnitude = cell[1:-1] if negative else cell
        if not pattern.fullmatch(magnitude):
            raise ValueError("An original financial row contains an unreadable number.")
        value = Decimal(magnitude.replace(",", ""))
        values.append(-value if negative else value)
    return tuple(values)


def spotify_interim_metrics(captures):
    """Make the native quarterly series with one exact source per period and metric."""
    result = {key: {} for key in _METRICS}
    for filing, response, acquired in captures:
        values = read_spotify_interim(filing, response, retrieved_at=acquired)
        for metric, points in values.items():
            for point in points:
                previous = result[metric].get(point["period_end"])
                if previous is None or previous["filed_at"] < point["filed_at"]:
                    result[metric][point["period_end"]] = point
                elif previous["filed_at"] == point["filed_at"] and previous != point:
                    raise ValueError("Two distinct sources claim the same quarter and report date.")
    if not result["revenue"]:
        return []
    return [{"id": key, "label": label, "unit": unit, "accounting_basis": "IFRS",
             "points": [result[key][end] for end in sorted(result[key], reverse=True)[:40]]}
            for key, (label, unit) in _METRICS.items()]


def _load_spotify_captures(directory, filings, *, now):
    manifest = directory / "receipts.json"
    if manifest.stat().st_size > 30_000:
        raise ValueError("The interim source manifest exceeds its size bound.")
    rows = json.loads(manifest.read_text(encoding="utf-8"))
    fields = {"accession", "filename", "filed", "url", "checked", "content_type"}
    if not isinstance(rows, list) or not 1 <= len(rows) <= 20 or any(not isinstance(row, dict) or set(row) != fields for row in rows):
        raise ValueError("Provide one to twenty original Spotify interim captures.")
    confirmed = {(item["accession"], item["filed_at"], item["document_url"]) for item in filings if item["form"] == "6-K"}
    captures = []
    for row in rows:
        filing = FilingIdentity("0001639920", row["accession"], "6-K", row["filename"], row["filed"])
        if ((filing.accession, filing.published_at, row["url"]) not in confirmed
                or row["url"] != filing.document_url(filing.primary_filename) or _stamp(row["checked"]) > _stamp(now)):
            raise ValueError("The capture does not match an original SEC submissions entry.")
        with (directory / filing.primary_filename).open("rb") as file:
            raw = file.read(MAX_STATEMENT_BYTES + 1)
        captures.append((filing, FetchResponse(200, raw, row["url"], row["content_type"]), row["checked"]))
    return captures


def load_spotify_metrics(directory, filings, *, now):
    captures = _load_spotify_captures(directory, filings, now=now)
    return spotify_interim_metrics(captures), max((captured for _, _, captured in captures), key=_stamp)


def load_spotify_revenue_mix(directory, filings, *, now):
    captures = _load_spotify_captures(directory, filings, now=now)
    filing, response, acquired = max(captures, key=lambda capture: capture[0].published_at)
    return {"quarterly": read_spotify_segment_mix(filing, response, retrieved_at=acquired)}
