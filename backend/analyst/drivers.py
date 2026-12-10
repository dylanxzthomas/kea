"""Value drivers: checking their history and their place in a memo. Pure functions.

An analyst names the few variables that decide a company's value. Nothing
about them is taken on trust. Each reported value of a driver must be found in
its quote and the quote in the release (see latest.figure_in_quote and
sources.quote_found); code then reports whether the driver moved with results
in the company's own record; and code checks that the memo's cases and
conditions are actually built on the drivers it named.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import math
from datetime import date

from .latest import figure_in_quote
from .sources import fold, quote_found

MINIMUM_QUARTERS = 8
MOVES_WITH = 0.5   # a correlation at or beyond this, on so few points, is "consistent", never proof


def verify_readings(readings: list, release_text: str) -> dict:
    """Keep a reported driver value only if the figure is in its quote and the quote is in the release.

    Each reading is {"driver", "period_end", "value", "quote"}; the value is as
    written in the quote (126.0 for "$126 billion", 71.5 for "71.5%").
    """
    folded = fold(release_text)
    kept, rejected = [], []
    for reading in readings or []:
        value, quote = reading.get("value"), str(reading.get("quote", ""))
        if not isinstance(value, (int, float)) or isinstance(value, bool):
            rejected.append({**reading, "why": "no number"})
        elif not quote_found(quote, folded):
            rejected.append({**reading, "why": "quote not found in the release"})
        elif not (figure_in_quote(value, quote) or (value == 0 and "0" in quote)):
            rejected.append({**reading, "why": "figure not found in its quote"})
        else:
            kept.append(reading)
    return {"kept": kept, "rejected": rejected}


def series(readings: list, driver: str) -> list:
    """One value per period for a driver, oldest first. A period reported twice keeps the later reading."""
    by_period = {}
    for reading in readings:
        if reading.get("driver") == driver and reading.get("period_end"):
            by_period[reading["period_end"]] = float(reading["value"])
    return [{"period_end": period, "value": by_period[period]} for period in sorted(by_period)]


def correlation(a: list, b: list) -> float | None:
    """Pearson correlation of two equal-length lists; None when it cannot be calculated."""
    n = len(a)
    if n != len(b) or n < 3:
        return None
    mean_a, mean_b = sum(a) / n, sum(b) / n
    var_a, var_b = sum((x - mean_a) ** 2 for x in a), sum((y - mean_b) ** 2 for y in b)
    if var_a <= 0 or var_b <= 0:
        return None
    return round(sum((x - mean_a) * (y - mean_b) for x, y in zip(a, b)) / math.sqrt(var_a * var_b), 3)


def _changes(points: list) -> dict:
    """Change from the quarter before, keyed by period end. A gap of more than one quarter gives no change."""
    return {later["period_end"]: later["value"] - earlier["value"] for earlier, later in zip(points, points[1:])
            if 60 <= _days(later["period_end"], earlier["period_end"]) <= 120}


def _pairs(driver: dict, result: dict, lag: int) -> list:
    """Driver and result values for the same quarter (lag 0) or the result one quarter later (lag 1).
    Quarter ends are matched within 20 days, since fiscal quarter ends drift."""
    out = []
    for period, value in driver.items():
        want = [p for p in result if abs(_days(p, period) - 91 * lag) <= 20]
        if want:
            out.append((value, result[want[0]]))
    return out


def history_test(driver_series: list, results: list, result_fields: tuple = ("revenue_growth_vs_year_ago", "operating_margin")) -> dict:
    """Did a driver go with the company's results in its own record?

    `driver_series` is the output of `series`; `results` are quarterly rows
    with "quarter_end" and the result fields. Two comparisons are made against
    each result, in the same quarter and the next one:
    - levels: the driver's value against the result's value;
    - changes: the quarter-to-quarter change in each, using adjacent quarters only.
    Levels can agree merely because both trended the same way over the period,
    so agreement in changes is the stronger finding.
    """
    if len(driver_series) < MINIMUM_QUARTERS:
        return {"quarters": len(driver_series), "verdict": "too few quarters to test", "tests": []}
    levels = {p["period_end"]: p["value"] for p in driver_series}
    changes = _changes(driver_series)
    tests, best = [], {"levels": None, "changes": None}
    for field in result_fields:
        rows = sorted(({"period_end": r["quarter_end"], "value": r[field]} for r in results
                       if r.get("quarter_end") and isinstance(r.get(field), (int, float))), key=lambda r: r["period_end"])
        result_levels, result_changes = {r["period_end"]: r["value"] for r in rows}, _changes(rows)
        for lag, when in ((0, "same quarter"), (1, "next quarter")):
            for kind, a, b in (("levels", levels, result_levels), ("changes", changes, result_changes)):
                pairs = _pairs(a, b, lag)
                r = correlation([x for x, _ in pairs], [y for _, y in pairs]) if len(pairs) >= MINIMUM_QUARTERS - 2 else None
                test = {"comparing": kind, "result": field, "when": when, "quarters_compared": len(pairs), "correlation": r}
                tests.append(test)
                if r is not None and (best[kind] is None or abs(r) > abs(best[kind]["correlation"])):
                    best[kind] = test
    in_levels = best["levels"] is not None and abs(best["levels"]["correlation"]) >= MOVES_WITH
    in_changes = best["changes"] is not None and abs(best["changes"]["correlation"]) >= MOVES_WITH
    if best["levels"] is None and best["changes"] is None:
        verdict = "too few matching quarters to test"
    elif in_changes and in_levels:
        verdict = "moved with results, in level and in quarter-to-quarter change"
    elif in_changes:
        verdict = "moved with results in quarter-to-quarter change"
    elif in_levels:
        verdict = "moved with results in level only, which a shared trend could explain"
    else:
        verdict = "did not move with results in the record"
    return {"quarters": len(driver_series), "verdict": verdict, "strongest_in_levels": best["levels"], "strongest_in_changes": best["changes"],
            "tests": tests, "caution": "A dozen quarters is a small sample. This can cast doubt on a driver; it cannot prove one."}


def _days(a: str, b: str) -> int:
    return (date.fromisoformat(a) - date.fromisoformat(b)).days


def check_structure(drivers: list, cases: list, change_conditions: list, known_ids: set) -> dict:
    """Is the memo actually built on the drivers it named?

    Every driver needs a current reading with a known source, or to be declared
    unknowable with a reason. Every case sets every driver. Every change
    condition names a driver.
    """
    names = [d.get("name") for d in drivers if d.get("name")]
    unread = []
    for driver in drivers:
        reading = driver.get("current_reading") or {}
        sourced = [c for c in reading.get("citations") or [] if c in known_ids]
        unknowable = bool(driver.get("unknowable")) and bool(str(driver.get("why_unknowable") or "").strip())
        if not sourced and not unknowable:
            unread.append(driver.get("name"))
    unset = []
    for case in cases:
        settings = {s.get("driver") for s in case.get("driver_settings") or [] if str(s.get("setting") or "").strip()}
        missing = [n for n in names if n not in settings]
        if missing:
            unset.append({"case": case.get("name"), "drivers_not_set": missing})
    untied = [c.get("condition") for c in change_conditions if c.get("driver") not in names]
    return {
        "three to six drivers": 3 <= len(names) <= 6,   # up to five named, and the blind-spot pass may add one
        "every driver has a sourced reading or is declared unknowable": not unread,
        "every case sets every driver": not unset and bool(cases),
        "every change condition names a driver": not untied and bool(change_conditions),
        "detail": {"drivers_without_a_reading": unread, "cases_missing_drivers": unset, "conditions_without_a_driver": untied},
    }
