"""Freeze every call when it is made and score it later. Pure functions.

Whether the calls are any good can only be shown by what happens after them.
Each memo is frozen with a fingerprint the day it is written, so a call can
never be reworded after the fact. Scoring compares each company's return with
the market's over the same period and reports every label and every
conviction level, including the ones that did badly. Nothing is left out for
looking bad, and a group too small to judge is marked as such.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import hashlib
import json

from .conviction import LABELS, spearman

FROZEN_FIELDS = ("ticker", "written_on", "share_price", "price_date", "label", "rank", "ranked_among", "conviction",
                 "implied_annual_return", "required_return")
MINIMUM_TO_JUDGE = 20   # fewer scored calls than this in a group is noise, not a result
FAVOURED, DISFAVOURED = ("Buy", "Strong Buy"), ("Avoid", "Strong Avoid")


def _fingerprint(fields: dict) -> str:
    return hashlib.sha256(json.dumps(fields, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


def freeze(memo: dict) -> dict:
    """The part of a memo that is a checkable call, with a fingerprint over it."""
    missing = [f for f in ("ticker", "written_on", "share_price", "label") if memo.get(f) in (None, "")]
    if missing:
        raise ValueError(f"A call cannot be frozen without: {', '.join(missing)}.")
    fields = {f: memo.get(f) for f in FROZEN_FIELDS}
    return {**fields, "fingerprint": _fingerprint(fields)}


def intact(record: dict) -> bool:
    """True when a frozen record still matches its fingerprint."""
    return record.get("fingerprint") == _fingerprint({f: record.get(f) for f in FROZEN_FIELDS})


def outcomes(records: list, *, prices_later: dict, market_return: float, dividends: dict | None = None) -> dict:
    """Each frozen call's return since it was made, and the return over the market's.

    `prices_later` and `dividends` (per share, paid since the call) are keyed by
    ticker. Every record must be from the same day, since one market return is
    used for all. Altered records and records with no later price are returned
    apart, never dropped silently.
    """
    dividends = dividends or {}
    if len({r.get("written_on") for r in records}) > 1:
        raise ValueError("Score calls made on the same day together; each day has its own market return.")
    scored, unscored, altered = [], [], []
    for record in records:
        ticker = record.get("ticker")
        if not intact(record):
            altered.append(ticker)
            continue
        later = prices_later.get(ticker)
        if not isinstance(later, (int, float)) or isinstance(later, bool) or later <= 0:
            unscored.append(ticker)
            continue
        made = (later + dividends.get(ticker, 0.0)) / record["share_price"] - 1
        gap = None
        if record.get("implied_annual_return") is not None and record.get("required_return") is not None:
            gap = record["implied_annual_return"] - record["required_return"]
        scored.append({"ticker": ticker, "label": record["label"], "conviction": record.get("conviction"),
                       "implied_minus_required": gap, "return": round(made, 4), "over_market": round(made - market_return, 4)})
    return {"scored": scored, "unscored": unscored, "altered": altered}


def _group(rows: list) -> dict:
    count = len(rows)
    if not count:
        return {"calls": 0, "average_over_market": None, "share_that_beat_the_market": None, "enough_to_judge": False}
    return {"calls": count,
            "average_over_market": round(sum(r["over_market"] for r in rows) / count, 4),
            "share_that_beat_the_market": round(sum(r["over_market"] > 0 for r in rows) / count, 3),
            "enough_to_judge": count >= MINIMUM_TO_JUDGE}


def summary(result: dict) -> dict:
    """The published record for one day's calls: every label and conviction level, good or bad."""
    rows = result["scored"]
    favoured = [r for r in rows if r["label"] in FAVOURED]
    disfavoured = [r for r in rows if r["label"] in DISFAVOURED]
    spread = None
    if favoured and disfavoured:
        spread = round(_group(favoured)["average_over_market"] - _group(disfavoured)["average_over_market"], 4)
    ranked = [r for r in rows if r["implied_minus_required"] is not None]
    return {
        "calls_scored": len(rows), "calls_without_a_price": result["unscored"], "records_altered": result["altered"],
        "by_label": {label: _group([r for r in rows if r["label"] == label]) for label in reversed(LABELS)},
        "by_conviction": {level: _group([r for r in rows if r["conviction"] == level]) for level in ("high", "medium", "low")},
        # What the labels are for: did the favoured companies do better than the disfavoured ones?
        "favoured_minus_disfavoured": spread,
        "favoured_minus_disfavoured_enough_to_judge": len(favoured) >= MINIMUM_TO_JUDGE and len(disfavoured) >= MINIMUM_TO_JUDGE,
        # 1 means the order of the calls matched the order of what happened; 0 means no relation.
        "rank_correlation": None if len(ranked) < MINIMUM_TO_JUDGE else spearman(
            {r["ticker"]: r["implied_minus_required"] for r in ranked}, {r["ticker"]: r["over_market"] for r in ranked}),
    }
