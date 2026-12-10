"""Bring trailing figures up to date from a results release. Pure functions.

A company publishes its results release days or weeks before the structured
figures for that quarter exist. Until they do, the rating would start from
earnings one quarter old. A reader extracts the new quarter's headline
figures from the release with a quote for each; this module decides whether
to believe them and rolls the trailing twelve months forward.

Nothing here is trusted on the reader's word: each figure must appear in its
quote, the quote must appear in the release (see sources.quote_found), and
the figures must agree with one another.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import re
from datetime import date

from .sources import fold, quote_found

FIELDS = ("revenue", "net_income", "eps_diluted", "diluted_shares")
SCALES = (1.0, 1e3, 1e6, 1e9)
TOLERANCE = 0.005


def figure_in_quote(value: float, quote: str) -> bool:
    """True when the quote states this number, at any usual scale.

    115_800_000_000 is found in "Revenue of $115.8 billion" and in a table row
    reading "115,800" in millions. A number that only shares digits with a
    longer one, such as 15.8 inside 115.8, is not found.
    """
    if not isinstance(value, (int, float)) or isinstance(value, bool) or value == 0:
        return False
    text = str(quote).replace("−", "-")
    for scale in SCALES:
        scaled = abs(value) / scale
        if scaled < 0.01:
            continue
        for decimals in (0, 1, 2, 3):
            for rendering in {f"{scaled:,.{decimals}f}", f"{scaled:.{decimals}f}"}:
                shown = float(rendering.replace(",", "")) * scale
                if abs(shown - abs(value)) > TOLERANCE * abs(value):
                    continue   # this rounding would lose too much to count as the same number
                if len(rendering.replace(",", "").replace(".", "").lstrip("0")) < 2:
                    continue   # a single digit matches almost anything
                if re.search(r"(?<![\d.,])" + re.escape(rendering) + r"(?![\d]|[.,]\d)", text):
                    return True
    return False


def verify_latest_quarter(extracted: dict, release_text: str) -> dict:
    """Keep each extracted figure only if it is in its quote and the quote is in the release.

    `extracted` is {"period_end": "YYYY-MM-DD", field: {"value": number, "quote": "..."}}.
    Returns {"period_end", "figures": {field: value}, "rejected": {field: reason}}.
    """
    folded = fold(release_text)
    figures, rejected = {}, {}
    for field in FIELDS:
        item = extracted.get(field)
        if not isinstance(item, dict) or not isinstance(item.get("value"), (int, float)):
            rejected[field] = "not given"
        elif not quote_found(str(item.get("quote", "")), folded):
            rejected[field] = "quote not found in the release"
        elif not figure_in_quote(item["value"], str(item["quote"])):
            rejected[field] = "figure not found in its quote"
        else:
            figures[field] = float(item["value"])
    # The three earnings figures must agree: earnings per share times shares is net income.
    if all(k in figures for k in ("net_income", "eps_diluted", "diluted_shares")):
        implied = figures["eps_diluted"] * figures["diluted_shares"]
        if abs(implied - figures["net_income"]) > 0.03 * abs(figures["net_income"]):
            for field in ("net_income", "eps_diluted", "diluted_shares"):
                rejected[field] = "earnings per share times shares does not match net income"
                figures.pop(field, None)
    return {"period_end": extracted.get("period_end"), "figures": figures, "rejected": rejected}


def _days_apart(a: str, b: str) -> int:
    return abs((date.fromisoformat(a) - date.fromisoformat(b)).days)


def roll_forward(trailing: dict, quarters: list, period_end: str, figures: dict) -> dict | None:
    """Trailing twelve months with the new quarter added and the same quarter a year ago removed.

    `trailing` has "four_quarters_ending" and the fields; `quarters` are the
    stored quarterly rows with "quarter_end". Returns None when it cannot be
    done safely: the new quarter does not directly follow the stored ones, the
    year-ago quarter is missing, or a needed figure was rejected.
    """
    last = trailing.get("four_quarters_ending")
    try:
        gap = (date.fromisoformat(period_end) - date.fromisoformat(last)).days
    except (TypeError, ValueError):
        return None
    if not 75 <= gap <= 105:   # one fiscal quarter later, allowing 13 and 14-week quarters
        return None
    year_ago = next((q for q in quarters if q.get("quarter_end") and 350 <= _days_apart(q["quarter_end"], period_end) <= 380
                     and date.fromisoformat(q["quarter_end"]) < date.fromisoformat(period_end)), None)
    if year_ago is None:
        return None
    out = {"four_quarters_ending": period_end}
    for field in ("revenue", "net_income", "eps_diluted"):
        if field not in figures or trailing.get(field) is None or year_ago.get(field) is None:
            return None
        out[field] = trailing[field] - year_ago[field] + figures[field]
    out["eps_diluted"] = round(out["eps_diluted"], 4)
    return out
