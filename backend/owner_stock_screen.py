"""Rank recent comparable SEC figures from Kea's retained US stock coverage.

Design: docs/design/company-research.md
"""

from collections import defaultdict
from dataclasses import dataclass
from datetime import date, timedelta
from decimal import Decimal, localcontext
import re
import sqlite3

from .financial_history import (METRICS, SUPPLEMENTAL_METRICS, US_GAAP_ISSUER_REVENUE, _BASIS, _CASH_FLOW_TAGS, _filed_comparison,
                                _latest_points, issuer_revenue_evidence, metric_concepts)
from .owner_industry import industry_window, valid_industry_code, _evidence
from .research_api import COMPANIES, ResearchError


STOCK_SCREEN_ROUTE = "/owner/v1/stock-screen"
SCREEN_FIELDS = {"revenue_growth", "operating_margin"}
CASH_SCREEN_FIELDS = {"cash_flow_margin", "free_cash_flow_margin"}
MARGIN_CHANGE_FIELD = "operating_margin_change"
LIABILITIES_FIELD = "liabilities_to_assets"
PROFIT_MARGIN_FIELDS = {"gross_margin": "gross_profit", "net_margin": "net_income"}
EXTENDED_SCREEN_VERSIONS = {"5": frozenset({MARGIN_CHANGE_FIELD}), "6": frozenset({LIABILITIES_FIELD}),
                            "7": frozenset(PROFIT_MARGIN_FIELDS)}
EXTENDED_SCREEN_FIELDS = frozenset().union(*EXTENDED_SCREEN_VERSIONS.values())
SCREEN_PERIODS = {"quarterly": 185, "annual": 540}
_ISSUER_LIMIT = 150
_WIDE_ISSUER_LIMIT = 350
_RESULT_LIMIT = 50
_REVENUE = next(item for item in METRICS if item.identifier == "revenue")
_OPERATING_INCOME = next(item for item in METRICS if item.identifier == "operating_income")
_REVENUE_TAGS = {"us-gaap": _REVENUE.us_gaap, "ifrs-full": _REVENUE.ifrs}
_OPERATING_TAGS = {"us-gaap": _OPERATING_INCOME.us_gaap, "ifrs-full": _OPERATING_INCOME.ifrs}
_PROFIT_TAGS = {metric.identifier: {"us-gaap": metric.us_gaap, "ifrs-full": metric.ifrs}
                for metric in (*METRICS, *SUPPLEMENTAL_METRICS) if metric.identifier in PROFIT_MARGIN_FIELDS.values()}
_OPERATING_CASH_TAGS = {taxonomy: tuple(tag for field, tag in tags if field == "operating")
                        for taxonomy, tags in _CASH_FLOW_TAGS.items()}
_CAPEX_TAGS = {taxonomy: tuple(tag for field, tag in tags if field == "capital_expenditure")
               for taxonomy, tags in _CASH_FLOW_TAGS.items()}
_CONCEPTS = ({name for group in (_REVENUE_TAGS, _OPERATING_TAGS) for tags in group.values() for name in tags}
             | set(US_GAAP_ISSUER_REVENUE.values()))
_CASH_CONCEPTS = {name for group in (_OPERATING_CASH_TAGS, _CAPEX_TAGS) for tags in group.values() for name in tags}
_ASSET_TAGS = {"us-gaap": ("Assets",), "ifrs-full": ("Assets",)}
_LIABILITY_TAGS = {"us-gaap": ("Liabilities",), "ifrs-full": ("Liabilities",)}
_BALANCE_CONCEPTS = {"Assets", "Liabilities"}
_SYMBOL_RANK = {company["symbol"]: index for index, company in enumerate(COMPANIES)}
_CURRENCY = re.compile(r"[A-Z]{3}\Z", re.ASCII)
_PERCENT_FLOOR = re.compile(r"-?(?:0|[1-9][0-9]{0,3})\Z", re.ASCII)


@dataclass(frozen=True)
class GrowthAndMargin:
    """Optional screen filter: minimum revenue growth and margin, in whole percent."""
    minimum_growth: int
    minimum_margin: int

    def __post_init__(self):
        if (type(self.minimum_growth) is not int or not -100 <= self.minimum_growth <= 1000
                or type(self.minimum_margin) is not int or not -1000 <= self.minimum_margin <= 100):
            raise ValueError("Choose whole percentage thresholds within the reported screen's limits.")

    @classmethod
    def parse(cls, growth, margin):
        """Build criteria from two whole-number percentage strings; raise ValueError otherwise."""
        if not all(_PERCENT_FLOOR.fullmatch(value) for value in (growth, margin)):
            raise ValueError("Choose whole percentage thresholds.")
        return cls(int(growth), int(margin))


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
        tags = metric_concepts(_REVENUE, taxonomy, cik) if taxonomy in _BASIS else ()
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


def _matching_amount(groups, key, current, tags, *, instant=False):
    taxonomy, _, unit = key
    start = "" if instant else current["period_start"]
    for concept in tags[taxonomy]:
        rows = groups.get((taxonomy, concept, unit), ())
        amounts = {row["val"] for row in rows if (row["accn"], row["start"], row["end"], row["form"], row["filed"]) == (
            current["accession"], start, current["period_end"], current["form"], current["filed_at"],
        )}
        if amounts:
            return (next(iter(amounts)), rows) if len(amounts) == 1 else None
    return None


def _observation_clock(rows, point, value, *, instant=False):
    start = "" if instant else point["period_start"]
    return min(row["observed_at"] for row in rows if (
        row["accn"], row["start"], row["end"], row["form"], row["filed"], row["val"],
    ) == (point["accession"], start, point["period_end"], point["form"], point["filed_at"], value))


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
    inputs = {}
    observed = _observation_clock(groups[key], current, current_value)
    if metric in ("revenue_growth", MARGIN_CHANGE_FIELD):
        previous = _filed_comparison(current, groups[key], period, cik, as_of)
        if previous is None or (prior_revenue := Decimal(previous["value"])) <= 0:
            return None
        observed = max(observed, _observation_clock(groups[key], previous, prior_revenue))
    if metric == "revenue_growth":
        numerator, denominator = current_value, prior_revenue
    elif metric == LIABILITIES_FIELD:
        assets = _matching_amount(groups, key, current, _ASSET_TAGS, instant=True)
        liabilities = _matching_amount(groups, key, current, _LIABILITY_TAGS, instant=True)
        if assets is None or liabilities is None or assets[0] <= 0 or liabilities[0] < 0:
            return None
        denominator, asset_rows = assets
        numerator, liability_rows = liabilities
        inputs["reported_assets"] = format(denominator, "f")
        inputs["reported_liabilities"] = format(numerator, "f")
        observed = max(observed, _observation_clock(asset_rows, current, denominator, instant=True),
                       _observation_clock(liability_rows, current, numerator, instant=True))
    elif metric in ("operating_margin", MARGIN_CHANGE_FIELD):
        operating = _matching_amount(groups, key, current, _OPERATING_TAGS)
        if operating is None:
            return None
        numerator, other_rows = operating
        denominator = current_value
        inputs["operating_income"] = format(numerator, "f")
        observed = max(observed, _observation_clock(other_rows, current, numerator))
        if previous is not None:
            preceding = _matching_amount(groups, key, previous, _OPERATING_TAGS)
            if preceding is None:
                return None
            prior_income, prior_rows = preceding
            inputs["previous_operating_income"] = format(prior_income, "f")
            observed = max(observed, _observation_clock(prior_rows, previous, prior_income))
    elif metric in PROFIT_MARGIN_FIELDS:
        field = PROFIT_MARGIN_FIELDS[metric]
        matched = _matching_amount(groups, key, current, _PROFIT_TAGS[field])
        if matched is None:
            return None
        numerator, other_rows = matched
        denominator = current_value
        inputs[f"reported_{field}"] = format(numerator, "f")
        observed = max(observed, _observation_clock(other_rows, current, numerator))
    else:
        operating_cash = _matching_amount(groups, key, current, _OPERATING_CASH_TAGS)
        if operating_cash is None:
            return None
        cash, other_rows = operating_cash
        numerator, denominator = cash, current_value
        observed = max(observed, _observation_clock(other_rows, current, cash))
        inputs["operating_cash_flow"] = format(cash, "f")
        if metric == "free_cash_flow_margin":
            invested = _matching_amount(groups, key, current, _CAPEX_TAGS)
            if invested is None or invested[0] < 0:
                return None
            capex, capex_rows = invested
            with localcontext() as calculation:
                calculation.prec = 46
                numerator = cash - capex
            inputs["capital_expenditure"] = format(capex, "f")
            inputs["free_cash_flow"] = format(numerator, "f")
            observed = max(observed, _observation_clock(capex_rows, current, capex))
    with localcontext() as calculation:
        calculation.prec = 46
        ratio = (numerator - denominator) / denominator if metric == "revenue_growth" else numerator / denominator
        if metric == MARGIN_CHANGE_FIELD:
            ratio -= prior_income / prior_revenue
        score = (ratio * 100).quantize(Decimal("0.000001"))
        if score == 0:
            score = abs(score)
    return score, {
        "listing": listing, "basis": _BASIS[key[0]], "unit": key[2], "percent": format(score, "f"),
        "revenue": current["value"], "operating_income": None,
        "previous_revenue": previous["value"] if previous else None,
        "previous_start": previous["period_start"] if previous else None,
        "previous_end": previous["period_end"] if previous else None,
        "period_start": current["period_start"], "period_end": current["period_end"],
        "form": current["form"], "accession": current["accession"], "filed_at": current["filed_at"],
        "source_url": current["filing_url"], "observed_at": observed,
        **issuer_revenue_evidence(cik, "revenue"),
        **inputs,
    }


def supported_screen(metric, period, *, expanded=False):
    """True if `metric` can be screened for `period`; expanded screens allow more metrics."""
    return period in SCREEN_PERIODS and (metric in SCREEN_FIELDS or (expanded and (
        metric in EXTENDED_SCREEN_FIELDS or (period == "annual" and metric in CASH_SCREEN_FIELDS)
    )))


def _filtered_signal(groups, listing, *, metric, period, as_of, cutoff, criteria):
    growth = _reported_signal(groups, listing, metric="revenue_growth", period=period, as_of=as_of, cutoff=cutoff)
    if growth is None:
        return None
    margin = _reported_signal(groups, listing, metric="operating_margin", period=period, as_of=as_of, cutoff=cutoff)
    if margin is None:
        return None
    growth_score, result = growth
    margin_score, operating = margin
    if any(result[field] != operating[field] for field in (
            "accession", "period_start", "period_end", "filed_at", "unit", "basis", "revenue")):
        return None
    current, prior = Decimal(result["revenue"]), Decimal(result["previous_revenue"])
    income = Decimal(operating["operating_income"])
    with localcontext() as calculation:
        calculation.prec = 46
        if (current - prior) * 100 < criteria.minimum_growth * prior or income * 100 < criteria.minimum_margin * current:
            return None
    score = growth_score if metric == "revenue_growth" else margin_score
    return score, {**result, "percent": format(score, "f"), "operating_income": operating["operating_income"],
                   "revenue_growth_percent": result["percent"], "operating_margin_percent": operating["percent"],
                   "observed_at": max(result["observed_at"], operating["observed_at"])}


def read_reported_screen(archive, catalog, *, metric, period, now, expanded=False, criteria=None, industry_code=None,
                         include_all_results=False):
    """Rank retained issuers by one reported SEC metric for the latest period.

    Looks back 185 days (quarterly) or 540 days (annual) from `now` and
    considers up to 150 issuers (350 when expanded). Results are sorted
    highest first (lowest first for liabilities) and capped at 50 unless
    `include_all_results`. The schema version records which options were used.
    """
    if not supported_screen(metric, period, expanded=expanded):
        raise ValueError("Choose a supported reported metric and fiscal period.")
    if criteria is not None and (not expanded or metric not in SCREEN_FIELDS or not isinstance(criteria, GrowthAndMargin)):
        raise ValueError("Growth and margin criteria require a compatible screen.")
    if industry_code is not None and (not expanded or not valid_industry_code(industry_code)):
        raise ValueError("Choose a four-digit SEC industry code.")
    captured_at, records = catalog
    as_of = date.fromisoformat(now[:10])
    cutoff = (as_of - timedelta(days=SCREEN_PERIODS[period])).isoformat()
    # Include enough history for an exact comparison inside the original filing.
    start = (as_of - timedelta(days=SCREEN_PERIODS[period] + 390)).isoformat()
    concepts = set(_CONCEPTS)
    if metric in CASH_SCREEN_FIELDS:
        concepts.update(_CASH_CONCEPTS)
    if metric == LIABILITIES_FIELD:
        concepts.update(_BALANCE_CONCEPTS)
    if metric in PROFIT_MARGIN_FIELDS:
        concepts.update(name for values in _PROFIT_TAGS[PROFIT_MARGIN_FIELDS[metric]].values() for name in values)
    limit = _WIDE_ISSUER_LIMIT if expanded else _ISSUER_LIMIT
    scope = {} if industry_code is None else {"industry": (industry_code, *industry_window(now))}
    try:
        if metric == LIABILITIES_FIELD:
            scope["include_instants"] = True
        universe, facts = archive.screen_inputs(observed_through=now, since=start, concepts=sorted(concepts), limit=limit, **scope)
    except sqlite3.Error as error:
        raise ResearchError("The reported archive could not be read.") from error
    primary_listings = _primary_listings(records)
    coverage = defaultdict(lambda: defaultdict(list))
    assignments = {}
    for fact in facts:
        if fact["cik"] in primary_listings and _CURRENCY.fullmatch(fact["unit"]):
            coverage[fact["cik"]][(fact["taxonomy"], fact["concept"], fact["unit"])].append(_sourced_row(fact))
            if industry_code is not None and fact["cik"] not in assignments:
                assignments[fact["cik"]] = {"code": industry_code, **_evidence(fact["cik"], fact["industry_name"], fact["industry_checked_at"])}
    rows = []
    ranking = _reported_signal if criteria is None else _filtered_signal
    conditions = {} if criteria is None else {"criteria": criteria}
    for cik, groups in coverage.items():
        signal = ranking(groups, primary_listings[cik], metric=metric, period=period, as_of=as_of.isoformat(),
                         cutoff=cutoff, **conditions)
        if signal is not None:
            if industry_code is not None:
                signal[1]["industry_assignment"] = assignments[cik]
            rows.append(signal)
    direction = 1 if metric == LIABILITIES_FIELD else -1
    rows.sort(key=lambda item: (direction * item[0], item[1]["listing"]["symbol"], item[1]["listing"]["cik"]))
    version = "sec-reported-screen-v1"
    if metric in EXTENDED_SCREEN_FIELDS:
        version = next(f"sec-reported-screen-v{key}" for key, fields in EXTENDED_SCREEN_VERSIONS.items() if metric in fields)
    elif industry_code is not None:
        version = "sec-reported-screen-v4"
    elif criteria is not None:
        version = "sec-reported-screen-v3"
    elif expanded:
        version = "sec-reported-screen-v2"
    displayed = rows if include_all_results else rows[:_RESULT_LIMIT]
    return {"schema_version": version, "metric": metric, "period": period,
            "catalog_retrieved_at": captured_at, "as_of": now, "oldest_period_end": cutoff,
            "archived_issuers": universe, "considered_issuers": min(universe, limit), "evaluated_listed": len(coverage),
            "matched": len(rows), "results": [row for _, row in displayed],
            **({"industry_code": industry_code} if industry_code is not None else {}),
            **({"criteria": {"minimum_growth": criteria.minimum_growth, "minimum_margin": criteria.minimum_margin}}
               if criteria is not None else {})}
