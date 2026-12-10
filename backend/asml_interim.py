"""Standalone ASML US GAAP quarters from original Form 6-K financial exhibits.

Design: docs/design/data-sources.md
"""

from dataclasses import dataclass
from datetime import date, timedelta
from decimal import Decimal
from hashlib import sha256
import json
import re

from .documents import FetchResponse, _VisibleTextParser, _reject_block_page
from .earnings_headline import _exhibit_html
from .source_documents import ExhibitSelection, FilingIdentity, IndexedDocument, MAX_INDEX_BYTES, _stamp, bind_exhibit


ASML_LISTING = "0000937966:ASML:Nasdaq"
_CIK = "0000937966"
_PRIMARY = "form6-kquarterlyfilings.htm"
_FILE_NAMES = {"financialstatementsusgaa.htm", "financial_statementsxusx.htm"}
_HEADER = re.compile(
    r"Three months ended (?:(Six|Nine|Twelve) months ended )?"
    r"((?:[A-Z][a-z]{2} [0-9]{1,2}, ){2,4})"
    r"\((?:unaudited, in millions €|Unaudited, €, in millions), except per share data\) "
    r"((?:[0-9]{4} ){2,4})Net system sales "
)
_MONTHS = {"Mar": 3, "Jun": 6, "Sep": 9, "Dec": 12}
_CUMULATIVE = {1: None, 2: "Six", 3: "Nine", 4: "Twelve"}
_NUMBER = r"(?:\([0-9,.]+\)|[0-9][0-9,.]*|—)"
_PRINTED = re.compile(r"(?:0|[1-9][0-9]{0,2}(?:,[0-9]{3})*)\.[0-9]{1,2}", re.ASCII)
_METRICS = {
    "revenue": ("Revenue", "EUR"),
    "gross_profit": ("Gross profit", "EUR"),
    "operating_income": ("Operating income", "EUR"),
    "net_income": ("Net income", "EUR"),
    "diluted_eps": ("Diluted EPS", "EUR/shares"),
}


@dataclass(frozen=True)
class ASMLStatement:
    """Quarterly metrics and revenue mix (plus annual mix for Q4) read from one ASML 6-K statement."""
    quarterly_metrics: dict
    quarterly_mix: dict
    annual_mix: dict | None


def _quarter_ends(submissions, confirmed, years):
    """Use dates from the issuer's exact quarterly submissions to bound each fiscal interval."""
    recent = submissions["filings"]["recent"]
    columns = ("accessionNumber", "filingDate", "reportDate", "form", "primaryDocument")
    records = {}
    for accession, filed, report, form, document in zip(*(recent[key] for key in columns), strict=True):
        if (accession, filed) not in confirmed or form != "6-K" or document != _PRIMARY:
            continue
        end = date.fromisoformat(report)
        if end.year not in years or end.month not in _MONTHS.values() or end.isoformat() != report:
            continue
        key = (end.year, end.month // 3)
        records.setdefault(key, set()).add((end, accession, filed))
    if any(len(choices) != 1 for choices in records.values()):
        raise ValueError("Multiple ASML quarterly submissions claim the same fiscal quarter.")
    return {key: choices.pop() for key, choices in records.items()}


def _reported_date(month_day, year):
    month, day = month_day.split(" ")
    return date(int(year), _MONTHS[month], int(day))


def _numbers(text, label, count):
    matches = re.findall(r"(?:\A| )" + re.escape(label) + r"((?: " + _NUMBER + r"){" + str(count) + r"})(?! " + _NUMBER + r")", text)
    if len(matches) != 1:
        raise ValueError("An ASML statement line has ambiguous or missing amounts.")
    values = []
    for number in matches[0].split():
        if number == "—":
            values.append(Decimal(0))
            continue
        negative = number.startswith("(")
        magnitude = number[1:-1] if negative else number
        if not _PRINTED.fullmatch(magnitude):
            raise ValueError("An ASML statement value has an unsupported notation.")
        value = Decimal(magnitude.replace(",", ""))
        values.append(-value if negative else value)
    return tuple(values)


def read_asml_statement(filing, bound, response, *, retrieved_at, ends):
    """Read an ASML EX-99.3 income statement from its exact 6-K exhibit.

    The response must match the index receipt. Columns must reconcile (sums
    within 0.2 million, EPS within 0.007) or ValueError is raised. Values are
    returned in whole euros except diluted EPS.
    """
    if (not isinstance(filing, FilingIdentity) or filing.cik != _CIK or filing.form != "6-K"
            or filing.primary_filename != _PRIMARY or not isinstance(bound, IndexedDocument) or bound.filing != filing
            or bound.selection.document_type != "EX-99.3"):
        raise ValueError("The ASML financial statement needs its exact index and quarterly Form 6-K.")
    url = bound.source_url
    selected = bound.selection
    if (not isinstance(response, FetchResponse) or response.status != 200 or response.final_url != url
            or response.content_encoding != "identity" or type(response.body) is not bytes
            or not bound.index_listed_bytes <= len(response.body) <= bound.index_listed_bytes + 512
            or _stamp(retrieved_at) < _stamp(bound.index_retrieved_at)):
        raise ValueError("The ASML exhibit response does not match the bounded index receipt.")
    html = _exhibit_html(response, selected.sequence, selected.filename, document_type=selected.document_type)
    parser = _VisibleTextParser()
    parser.feed(html)
    parser.close()
    visible = parser.visible_text()
    _reject_block_page(html, visible)
    lines = [" ".join(line.split()) for line in visible.splitlines() if line.strip()]
    statement = [(line, match) for line in lines if (match := _HEADER.match(line))
                 and "Summary US GAAP Consolidated Statements of Operations" in line]
    if len(statement) != 1 or not any("accounting principles generally accepted in the United States of America" in line for line in lines):
        raise ValueError("One ASML US GAAP statement must identify both standalone and any cumulative columns.")
    text, header = statement[0]
    year_labels = header[3].split()
    end_labels = header[2].rstrip(", ").split(", ")
    count = len(year_labels)
    if count not in {2, 4} or len(end_labels) != count:
        raise ValueError("The ASML fiscal column headers disagree.")
    dates = tuple(_reported_date(end, year) for end, year in zip(end_labels, year_labels, strict=True))
    prior, current = dates[:2]
    quarter = current.month // 3
    published = date.fromisoformat(filing.published_at)
    if (quarter not in _CUMULATIVE or current.month not in _MONTHS.values() or prior.month != current.month
            or prior.year != current.year - 1 or header[1] != _CUMULATIVE[quarter]
            or (count != 2 if quarter == 1 else count != 4 or dates[2:] != dates[:2])
            or not 0 <= (published - current).days <= 90
            or ends.get((current.year, quarter)) != (current, filing.accession, filing.published_at)):
        raise ValueError("The first ASML values must belong to this filing's exact quarter and its prior-year quarter.")
    starts = []
    for end in (prior, current):
        matched = ends.get((end.year, quarter))
        if matched is None or matched[0] != end:
            raise ValueError("The ASML quarter is missing from original submissions.")
        if quarter == 1:
            start = date(end.year, 1, 1)
        else:
            earlier = ends.get((end.year, quarter - 1))
            if earlier is None:
                raise ValueError("The ASML quarter has no verified prior period end.")
            start = earlier[0] + timedelta(days=1)
        if not 77 <= (end - start).days + 1 <= 105:
            raise ValueError("The ASML quarter length conflicts with the underlying filings.")
        starts.append(start)

    values = {key: _numbers(text, label, count) for key, label in (
        ("systems", "Net system sales"), ("services", "Net service and field option sales"),
        ("revenue", "Total net sales"), ("cost", "Total cost of sales"), ("gross_profit", "Gross profit"),
        ("research", "Research and development costs"), ("sales", "Selling, general and administrative costs"),
        ("operating_income", "Income from operations"), ("after_tax", "Income after income taxes"),
        ("equity_income", "Profit related to equity method investments"), ("net_income", "Net income"),
        ("diluted_eps", "Diluted net income per ordinary share"), ("shares", "Diluted"),
    )}
    for i in range(count):
        a = {key: amounts[i] for key, amounts in values.items()}
        equations = (
            a["systems"] + a["services"] - a["revenue"],
            a["revenue"] + a["cost"] - a["gross_profit"],
            a["gross_profit"] + a["research"] + a["sales"] - a["operating_income"],
            a["after_tax"] + a["equity_income"] - a["net_income"],
        )
        if (a["revenue"] <= 0 or a["shares"] <= 0 or any(abs(value) > Decimal("0.2") for value in equations)
                or abs(a["net_income"] / a["shares"] - a["diluted_eps"]) > Decimal("0.007")):
            raise ValueError("The original ASML statement columns do not reconcile at printed precision.")
    digest = sha256(response.body).hexdigest()
    points = {
        key: [{"value": format(amount if key == "diluted_eps" else amount * 1_000_000, "f"),
               "period_start": start.isoformat(), "period_end": end.isoformat(),
               "form": "6-K", "filed_at": filing.published_at, "accession": filing.accession, "filing_url": url,
               "source_sha256": digest, "source_retrieved_at": retrieved_at}
              for start, end, amount in zip(starts, dates[:2], values[key][:2], strict=True)]
        for key in _METRICS
    }
    quarterly_mix = _revenue_mix(values, (0, 1), starts, dates[:2], filing, url, retrieved_at, digest, quarter)
    annual_mix = None
    if quarter == 4:
        annual_mix = _revenue_mix(values, (2, 3), [date(end.year, 1, 1) for end in dates[2:]], dates[2:],
                                  filing, url, retrieved_at, digest, None)
    return ASMLStatement(points, quarterly_mix, annual_mix)


def _revenue_mix(values, indices, starts, ends, filing, url, retrieved_at, digest, quarter):
    periods = []
    for i, start, end in zip(indices, starts, ends, strict=True):
        systems, services, total = (int(values[key][i] * 1_000_000) for key in ("systems", "services", "revenue"))
        if min(systems, services) < 0 or systems + services != total:
            raise ValueError("The ASML revenue split does not exactly reconcile to reported net sales.")
        periods.append({"fiscal_year": end.year, "period_start": start.isoformat(), "period_end": end.isoformat(),
                        "total": str(total), "components": {"system_sales": str(systems), "service_and_upgrades": str(services)}})
    return {"kind": "asml_net_sales", "unit": "EUR", "source_url": url, "accession": filing.accession,
            "filed_at": filing.published_at, "retrieved_at": retrieved_at, "source_sha256": digest,
            "periods": list(reversed(periods)), **({"fiscal_quarter": quarter} if quarter is not None else {})}


def _load_asml_statements(directory, filings, submissions, *, now):
    manifest = directory / "receipts.json"
    if manifest.stat().st_size > 30_000:
        raise ValueError("The ASML source manifest exceeds its byte limit.")
    rows = json.loads(manifest.read_text(encoding="utf-8"))
    fields = {"accession", "filed", "period_end", "filename", "index_url", "index_checked", "index_content_type",
              "exhibit_url", "exhibit_checked", "exhibit_content_type"}
    if not isinstance(rows, list) or not 1 <= len(rows) <= 12 or any(not isinstance(row, dict) or set(row) != fields for row in rows):
        raise ValueError("Provide one to twelve original ASML quarterly captures.")
    confirmed = {(item["accession"], item["filed_at"]) for item in filings if item["form"] == "6-K"
                 and item["document_url"].endswith("/" + _PRIMARY)}
    years = {date.fromisoformat(row["period_end"]).year - offset for row in rows for offset in (0, 1)}
    ends = _quarter_ends(submissions, confirmed, years)
    reports = []
    seen = set()
    for row in rows:
        filing = FilingIdentity(_CIK, row["accession"], "6-K", _PRIMARY, row["filed"])
        end = date.fromisoformat(row["period_end"])
        if ((filing.accession, filing.published_at) not in confirmed or filing.accession in seen
                or ends.get((end.year, end.month // 3)) != (end, filing.accession, filing.published_at)
                or row["filename"] not in _FILE_NAMES or row["exhibit_url"] != filing.document_url(row["filename"])
                or _stamp(row["exhibit_checked"]) > _stamp(now)):
            raise ValueError("An original ASML capture does not match the retained submissions.")
        seen.add(filing.accession)
        root = directory / filing.accession
        selection = ExhibitSelection(row["filename"], 4, "EX-99.3")
        with (root / "index.htm").open("rb") as index:
            bound = bind_exhibit(index.read(MAX_INDEX_BYTES + 1), index_url=row["index_url"], retrieved_at=row["index_checked"],
                                 content_type=row["index_content_type"], filing=filing, selection=selection)
        with (root / selection.filename).open("rb") as exhibit:
            body = exhibit.read(bound.index_listed_bytes + 513)
        response = FetchResponse(200, body, row["exhibit_url"], row["exhibit_content_type"])
        reports.append(read_asml_statement(filing, bound, response, retrieved_at=row["exhibit_checked"], ends=ends))
    return reports


def load_asml_metrics(directory, filings, submissions, *, now):
    """Combine cached ASML statements into per-metric quarterly series, newest first.

    When two reports cover a quarter, the later filing wins; two different
    values from the same filing date raise ValueError. Also returns the latest
    retrieval time.
    """
    reports = _load_asml_statements(directory, filings, submissions, now=now)
    result = {key: {} for key in _METRICS}
    for report in reports:
        for metric, points in report.quarterly_metrics.items():
            for point in points:
                previous = result[metric].get(point["period_end"])
                if previous is None or previous["filed_at"] < point["filed_at"]:
                    result[metric][point["period_end"]] = point
                elif previous["filed_at"] == point["filed_at"] and previous != point:
                    raise ValueError("Two distinct ASML sources claim the same fiscal quarter and report date.")
    return ([{"id": key, "label": label, "unit": unit, "accounting_basis": "US GAAP",
              "points": [result[key][end] for end in sorted(result[key], reverse=True)]}
             for key, (label, unit) in _METRICS.items()],
            max((report.quarterly_mix["retrieved_at"] for report in reports), key=_stamp))


def load_asml_revenue_mix(directory, filings, submissions, *, now):
    """Return the latest quarterly and annual ASML revenue mix from cached statements."""
    statements = _load_asml_statements(directory, filings, submissions, now=now)
    latest = lambda reports: max(reports, key=lambda report: report["periods"][0]["period_end"], default=None)
    return {"quarterly": latest(report.quarterly_mix for report in statements),
            "annual": latest(report.annual_mix for report in statements if report.annual_mix is not None)}
