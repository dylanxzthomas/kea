"""Rank recent comparable SEC figures from Kea's retained US stock coverage."""

from collections import defaultdict
from datetime import date, timedelta
from decimal import Decimal, localcontext
import re
import sqlite3

from .financial_history import METRICS, _BASIS, _filed_comparison, _latest_points
from .research_api import COMPANIES, ResearchError


STOCK_SCREEN_ROUTE = "/owner/v1/stock-screen"
SCREEN_FIELDS = {"revenue_growth", "operating_margin"}
SCREEN_PERIODS = {"quarterly": 185, "annual": 540}
_ISSUER_LIMIT = 150
_RESULT_LIMIT = 50
_REVENUE = next(item for item in METRICS if item.identifier == "revenue")
_OPERATING_INCOME = next(item for item in METRICS if item.identifier == "operating_income")
_REVENUE_TAGS = {"us-gaap": _REVENUE.us_gaap, "ifrs-full": _REVENUE.ifrs}
_OPERATING_TAGS = {"us-gaap": _OPERATING_INCOME.us_gaap, "ifrs-full": _OPERATING_INCOME.ifrs}
_CONCEPTS = sorted({name for group in (_REVENUE_TAGS, _OPERATING_TAGS) for tags in group.values() for name in tags})
_SYMBOL_RANK = {company["symbol"]: index for index, company in enumerate(COMPANIES)}
_CURRENCY = re.compile(r"[A-Z]{3}\Z", re.ASCII)


def _sourced_row(item):
    return {"start": item["period_start"], "end": item["period_end"], "accn": item["accession"],
            "form": item["form"], "filed": item["filed_at"], "val": Decimal(item["value"]),
            "observed_at": item["observed_at"]}


def _primary_listings(catalog):
    """SEC issuer fundamentals should appear once, with one exact current listing to open."""
    selections = {}
    for listing in catalog.values():
        symbol, cik, exchange = (listing[key] for key in ("symbol", "cik", "exchange"))
        rank = (_SYMBOL_RANK.get(symbol, len(_SYMBOL_RANK)), len(symbol), symbol, exchange)
        if cik not in selections or rank < selections[cik][0]:
            selections[cik] = (rank, listing)
    return {cik: pair[1] for cik, pair in selections.items()}


def _current_revenue(groups, cik, period, as_of, cutoff):
    newest = None
    candidates = []
    for key, values in groups.items():
        taxonomy, concept, unit = key
        tags = _REVENUE_TAGS.get(taxonomy, ())
        if concept not in tags:
            continue
        series = _latest_points(values, cik, as_of)[period]
        if not series or series[0]["period_end"] < cutoff:
            continue
        current = series[0]
        clocks = current["period_end"], current["filed_at"]
        if newest is None or clocks > newest:
            newest, candidates = clocks, []
        if clocks == newest:
            candidates.append((tags.index(concept), key, current))
    if not candidates or len({(key[0], key[2]) for _, key, _ in candidates}) != 1:
        return None  # Do not infer a reporting currency or mix accounting bases.
    _, key, current = min(candidates, key=lambda item: item[0])
    return key, current


def _matching_operating_amount(groups, key, current):
    taxonomy, _, unit = key
    for concept in _OPERATING_TAGS[taxonomy]:
        rows = groups.get((taxonomy, concept, unit), ())
        amounts = {row["val"] for row in rows if (row["accn"], row["start"], row["end"], row["form"], row["filed"]) == (
            current["accession"], current["period_start"], current["period_end"], current["form"], current["filed_at"],
        )}
        if amounts:
            return (next(iter(amounts)), rows) if len(amounts) == 1 else None
    return None


def _observation_clock(rows, point, value):
    return min(row["observed_at"] for row in rows if (
        row["accn"], row["start"], row["end"], row["form"], row["filed"], row["val"],
    ) == (point["accession"], point["period_start"], point["period_end"], point["form"], point["filed_at"], value))


def _reported_signal(groups, listing, *, metric, period, as_of, cutoff):
    cik = listing["cik"]
    match = _current_revenue(groups, cik, period, as_of, cutoff)
    if match is None:
        return None
    key, current = match
    current_value = Decimal(current["value"])
    if current_value <= 0:
        return None
    previous = None
    observed = _observation_clock(groups[key], current, current_value)
    if metric == "revenue_growth":
        previous = _filed_comparison(current, groups[key], period, cik, as_of)
        if previous is None or Decimal(previous["value"]) <= 0:
            return None
        denominator = Decimal(previous["value"])
        other_clock = _observation_clock(groups[key], previous, denominator)
        numerator = current_value
    else:
        operating = _matching_operating_amount(groups, key, current)
        if operating is None:
            return None
        numerator, other_rows = operating
        denominator = current_value
        other_clock = _observation_clock(other_rows, current, numerator)
    with localcontext() as calculation:
        calculation.prec = 46
        ratio = (numerator - denominator) / denominator if previous else numerator / denominator
        score = (ratio * 100).quantize(Decimal("0.000001"))
        if score == 0:
            score = abs(score)
    return score, {
        "listing": listing, "basis": _BASIS[key[0]], "unit": key[2], "percent": format(score, "f"),
        "revenue": current["value"], "operating_income": None if previous else format(numerator, "f"),
        "previous_revenue": previous["value"] if previous else None,
        "previous_start": previous["period_start"] if previous else None,
        "previous_end": previous["period_end"] if previous else None,
        "period_start": current["period_start"], "period_end": current["period_end"],
        "form": current["form"], "accession": current["accession"], "filed_at": current["filed_at"],
        "source_url": current["filing_url"], "observed_at": max(observed, other_clock),
    }


def read_reported_screen(archive, catalog, *, metric, period, now):
    if metric not in SCREEN_FIELDS or period not in SCREEN_PERIODS:
        raise ValueError("Choose a supported reported metric and fiscal period.")
    captured_at, records = catalog
    as_of = date.fromisoformat(now[:10])
    cutoff = (as_of - timedelta(days=SCREEN_PERIODS[period])).isoformat()
    # Include enough history for an exact comparison inside the original filing.
    start = (as_of - timedelta(days=SCREEN_PERIODS[period] + 390)).isoformat()
    try:
        universe, facts = archive.screen_inputs(observed_through=now, since=start, concepts=_CONCEPTS, limit=_ISSUER_LIMIT)
    except sqlite3.Error as error:
        raise ResearchError("The reported archive could not be read.") from error
    primary_listings = _primary_listings(records)
    coverage = defaultdict(lambda: defaultdict(list))
    for fact in facts:
        if fact["cik"] in primary_listings and _CURRENCY.fullmatch(fact["unit"]):
            coverage[fact["cik"]][(fact["taxonomy"], fact["concept"], fact["unit"])].append(_sourced_row(fact))
    rows = []
    for cik, groups in coverage.items():
        signal = _reported_signal(groups, primary_listings[cik], metric=metric, period=period, as_of=as_of.isoformat(), cutoff=cutoff)
        if signal is not None:
            rows.append(signal)
    rows.sort(key=lambda item: (-item[0], item[1]["listing"]["symbol"], item[1]["listing"]["cik"]))
    return {"schema_version": "sec-reported-screen-v1", "metric": metric, "period": period,
            "catalog_retrieved_at": captured_at, "as_of": now, "oldest_period_end": cutoff,
            "archived_issuers": universe, "considered_issuers": min(universe, _ISSUER_LIMIT), "evaluated_listed": len(coverage),
            "matched": len(rows), "results": [row for _, row in rows[:_RESULT_LIMIT]]}
