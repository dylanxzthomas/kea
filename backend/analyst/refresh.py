"""When to redo a memo, and what changed when it was redone. Pure functions.

A memo is refreshed on events, never on a timer: a new annual or quarterly
report, a results release, a date the memo itself promised to check something
by, or a share price more than ten percent from the price it was written at.
The first three need research. A price move alone needs only arithmetic:
ratings.evaluate on the stored cases at the new price, then the rank.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from datetime import date

from .conviction import LABELS

PRICE_MOVE = 0.10
RESEARCH_KINDS = ("annual-report", "quarterly-report", "results-release")
CONVICTION = ("low", "medium", "high")

RESEARCH, RECALCULATE, NONE = "research", "recalculate", "none"


def _day(value) -> date | None:
    try:
        return date.fromisoformat(str(value)[:10])
    except ValueError:
        return None


def new_documents(documents_read: list, filings_now: list) -> list:
    """Filings the memo has not read that are newer than the newest it read of the same kind."""
    read_ids = {d.get("doc_id") for d in documents_read}
    newest = {}
    for document in documents_read:
        filed = _day(document.get("filed"))
        if filed and (document.get("kind") not in newest or filed > newest[document["kind"]]):
            newest[document["kind"]] = filed
    found = []
    for filing in filings_now:
        kind, filed = filing.get("kind"), _day(filing.get("filed"))
        if kind not in RESEARCH_KINDS or filing.get("doc_id") in read_ids or filed is None:
            continue
        if kind not in newest or filed > newest[kind]:
            found.append(filing)
    return sorted(found, key=lambda f: f["filed"])


def conditions_due(change_conditions: list, today: str) -> list:
    """The memo's own change conditions whose check-by date has arrived."""
    now = _day(today)
    if now is None:
        return []
    return [c for c in change_conditions if _day(c.get("check_by")) and _day(c["check_by"]) <= now]


def decide(*, last_price: float, documents_read: list, change_conditions: list,
           price_now: float | None, today: str, filings_now: list) -> dict:
    """What to do with a stored memo today.

    Returns {"action": "research" | "recalculate" | "none", "reasons", "new_documents",
    "conditions_due", "price_move"}. Research outranks recalculation, since
    research ends with a recalculation at the current price anyway.
    """
    fresh = new_documents(documents_read, filings_now)
    due = conditions_due(change_conditions, today)
    move = None
    if price_now and last_price and price_now > 0 and last_price > 0:
        move = round(price_now / last_price - 1, 4)
    reasons = [f"New {f['kind'].replace('-', ' ')} filed {f['filed']}." for f in fresh]
    reasons += [f"The memo said to check by {c['check_by']}: {c.get('measure') or c.get('condition')}." for c in due]
    if fresh or due:
        action = RESEARCH
    elif move is not None and abs(move) > PRICE_MOVE:
        action = RECALCULATE
        reasons.append(f"The share price is {abs(move):.0%} {'above' if move > 0 else 'below'} the price the memo was written at.")
    else:
        action = NONE
    return {"action": action, "reasons": reasons, "new_documents": [f.get("doc_id") for f in fresh],
            "conditions_due": due, "price_move": move}


def _step(scale: tuple, before, after) -> dict | None:
    if before == after or before not in scale or after not in scale:
        return None
    return {"from": before, "to": after, "direction": "up" if scale.index(after) > scale.index(before) else "down"}


def what_changed(before: dict, after: dict) -> dict:
    """Compare two memos for the same company, in the contract shape.

    `tell_the_reader` is true only when the word or the conviction changed.
    A price that moved without changing either is not news.
    """
    label = _step(LABELS, before.get("label"), after.get("label"))
    conviction = _step(CONVICTION, before.get("conviction"), after.get("conviction"))
    a, b = before.get("implied_annual_return"), after.get("implied_annual_return")
    return {
        "tell_the_reader": bool(label or conviction),
        "label": label, "conviction": conviction,
        "implied_return_change": None if a is None or b is None else round(b - a, 4),
        "rank": {"from": before.get("rank"), "to": after.get("rank")},
        "share_price": {"from": before.get("share_price"), "to": after.get("share_price")},
    }
