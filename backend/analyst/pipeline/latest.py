"""Ported from analyst-lab/latest.py (November 2026) for the backend analyst job.

Use the newest results release when the stored figures are a quarter behind.

The cheapest model pulls the new quarter's headline figures out of the
release with a quote for each. Code keeps a figure only if it is in its
quote, the quote is in the release, and the earnings figures agree with one
another, then rolls the trailing twelve months forward. If any of that
fails the figures are left as they were and the reason is recorded.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import copy
import json
import sys
from pathlib import Path

from .paths import LAB, ASSETS

from .. import latest as rules  # noqa: E402

from . import documents  # noqa: E402
from . import key  # noqa: E402
from . import model  # noqa: E402
from . import providers  # noqa: E402

WORK = LAB / "memos-work"

EXTRACT = """You are reading a company's quarterly results release. Extract four figures for the quarter the release reports (the most recent quarter, not the year, not a prior quarter, not guidance), on a GAAP basis:

- revenue
- net_income
- eps_diluted (diluted earnings per share)
- diluted_shares (weighted average diluted shares used for earnings per share)

Take them from the financial statement tables where they exist, since those are the most precise. Give each value as a plain number in units (dollars or shares, not millions), and a "quote": the line of the release the figure comes from, copied word for word, at least 20 characters, containing the figure as printed. Code checks that the figure appears in the quote and the quote in the release. Also give "period_end", the last day of the quarter, as YYYY-MM-DD.

Reply with one JSON object and nothing else:
{"period_end": "YYYY-MM-DD", "revenue": {"value": number, "quote": "..."}, "net_income": {"value": number, "quote": "..."}, "eps_diluted": {"value": number, "quote": "..."}, "diluted_shares": {"value": number, "quote": "..."}}
"""


def extract(cik: str, release: dict, setup: str) -> dict:
    """Haiku extracts the release's quarter figures with quotes, then latest.verify_latest_quarter decides
    which to keep. Cached per CIK and release (not per setup), so a release is read once."""
    path = WORK / f'{cik}.{release["doc_id"]}.latest.json'
    if path.exists():
        return json.loads(path.read_text())
    text = documents.text_of(cik, release["doc_id"])
    reply = providers.call("haiku", EXTRACT, "RESULTS RELEASE\n\n" + text,
                           tag={"setup": setup, "cik": cik, "repeat": 1, "role": "read:latest-quarter", "attempt": 1}, effort="low", max_tokens=8000)
    try:
        raw = providers.parse_json(reply)
    except ValueError:
        raw = {}
    result = {"extracted": raw, **rules.verify_latest_quarter(raw, text)}
    WORK.mkdir(exist_ok=True)
    path.write_text(json.dumps(result, indent=1))
    return result


def bring_up_to_date(evidence: dict, checked: dict, release: dict) -> tuple[dict, dict]:
    """Returns the evidence to use and a note on what was done. The stored evidence is not changed."""
    figures, period_end = checked["figures"], checked.get("period_end")
    trailing = rules.roll_forward(evidence["trailing_twelve_months"], evidence["quarters"], period_end, figures) if period_end else None
    block = evidence.get("multiple_model")
    if trailing is None or "diluted_shares" not in figures or not block:
        return evidence, {"updated": False, "why_not": checked["rejected"] or "the release's quarter does not directly follow the stored figures, or the year-ago quarter is missing"}
    ev = copy.deepcopy(evidence)
    ev["quarters"].append({"quarter_end": period_end, **figures, "source": f"results release filed {release['filed']}; not yet in the filed quarterly report"})
    old = ev["trailing_twelve_months"]
    ev["trailing_twelve_months"] = {**old, **trailing, "operating_income": None,
                                    "note": f"Rolled forward by code from the results release filed {release['filed']}. Operating income for the new quarter is not included."}
    price, eps = block["share_price_usd"], trailing["eps_diluted"]
    revenue_per_share = round(trailing["revenue"] / figures["diluted_shares"], 4)
    block = ev["multiple_model"]
    block["reported_earnings_per_share"] = eps if eps > 0 else None
    block["revenue_per_share"] = revenue_per_share
    pe = round(price / eps, 2) if eps > 0 else None
    block["multiple_of_reported_earnings_today"] = pe
    k = block["required_return"]
    block["years_of_advantage_the_price_pays_for"] = (
        {f"earnings_growth_{int(g * 100)}pct": {f"return_on_new_investment_{int(r * 100)}pct": model.implied_years(pe, g, r, k) for r in key.RETURNS}
         for g in key.GROWTHS} if pe else "not calculable on reported earnings, which are zero or negative; use a normal margin")
    valuation = ev.get("valuation_calculated_by_code") or {}
    if "price_to_earnings_trailing_twelve_months" in valuation and pe:
        valuation["price_to_earnings_trailing_twelve_months"] = pe
    note = {"updated": True, "period_end": period_end, "from": {k2: old.get(k2) for k2 in ("four_quarters_ending", "revenue", "net_income", "eps_diluted")},
            "to": trailing, "earnings_per_share": eps, "revenue_per_share": revenue_per_share, "multiple_of_trailing_earnings": pe,
            "still_one_quarter_old": "balance sheet items, annual figures and ratios, cash flow, and the other valuation ratios"}
    ev["figures_note"] = (f"Trailing revenue, net income and earnings per share, and the multiple model's starting earnings, include the quarter ended {period_end} "
                          f"from the results release filed {release['filed']}; code checked each figure against the release. "
                          f"Still one quarter old: {note['still_one_quarter_old']}.")
    return ev, note
