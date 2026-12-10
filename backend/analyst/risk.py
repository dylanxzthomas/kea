"""Required returns: the market's, and a company's risk adjustment.

Both are conventions applied the same way to every company, so that neither
the market level nor a company's riskiness is left to a model's disposition.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import value_model

PREMIUM_CAP_POINTS = 4.0
ORDINARY_COMPANY_POINTS = 0.5   # taken off so an ordinary large company gets no premium


def market_required_return(market_multiple: float, growth: float = 0.06, return_on_new_investment: float = 0.18,
                           advantage_years: float = 20) -> float:
    """The return at which the market's own multiple is justified by typical drivers.

    Calibrating to the market means an average company at the market's
    multiple is fairly priced. The default drivers are conventions; the choice
    of `advantage_years` moves where Buy and Avoid fall and should be shown
    alongside any rating.
    """
    low, high = 0.03, 0.12
    for _ in range(60):
        mid = (low + high) / 2
        if value_model.warranted_multiple(growth, return_on_new_investment, advantage_years, mid) > market_multiple:
            low = mid
        else:
            high = mid
    return round((low + high) / 2, 4)


def risk_premium(net_income: list, operating_margin: list, revenue_growth: list,
                 total_debt: float | None, operating_income: float | None, is_lender: bool = False) -> dict:
    """Extra required return for a riskier business, from its own record.

    Each list is oldest first and may hold None. Returns the premium as a
    fraction (0.015 = 1.5 points) and the reasons.
    """
    points, reasons = 0.0, []
    known = [v for v in net_income if v is not None]
    losses = sum(1 for v in known if v < 0)
    if known and known[-1] < 0:
        points += 1.0
        reasons.append("a net loss in the latest fiscal year (+1.0)")
    if losses >= 3:
        points += 1.0
        reasons.append(f"{losses} loss years in the last {len(known)} (+1.0)")
    elif losses >= 1:
        points += 0.5
        reasons.append(f"{losses} loss year(s) in the last {len(known)} (+0.5)")
    margins = [m for m in operating_margin if m is not None]
    if len(margins) >= 5:
        mean = sum(margins) / len(margins)
        spread = (sum((m - mean) ** 2 for m in margins) / len(margins)) ** 0.5
        if spread > 0.08:
            points += 1.0
            reasons.append(f"operating margin has swung widely, {spread * 100:.0f} points standard deviation (+1.0)")
        elif spread > 0.03:
            points += 0.5
            reasons.append(f"operating margin has moved {spread * 100:.0f} points standard deviation (+0.5)")
    if any(g is not None and g < -0.10 for g in revenue_growth):
        points += 0.5
        reasons.append("revenue fell more than 10% in at least one year (+0.5)")
    if is_lender:
        points += 0.5
        reasons.append("a lender or financial company, where borrowing is the business (+0.5)")
    elif total_debt:
        if operating_income is None or operating_income <= 0:
            points += 1.0
            reasons.append("debt with no operating profit to service it (+1.0)")
        elif total_debt / operating_income > 4:
            points += 0.5
            reasons.append(f"debt is {total_debt / operating_income:.1f} times operating income (+0.5)")
    premium = (min(points, PREMIUM_CAP_POINTS) - ORDINARY_COMPANY_POINTS) / 100
    return {"premium": round(premium, 4),
            "reasons": reasons or ["a steady record: no losses, stable margins, modest debt"]}
