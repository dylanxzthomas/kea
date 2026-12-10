"""Ported from analyst-lab/scenarios.py (November 2026) for the backend analyst job.

Turn an analyst's stated cases into returns, ratings and price levels.

The analyst chooses growth, return on new investment and how long the
advantage lasts, and argues for them. Code works out the multiple those
drivers justify and, from it, the return for several holding periods, a
rating against the company's risk-adjusted required return, whether the
stock clears a range of investor hurdle rates, and the prices at which the
rating would change.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import model

HORIZONS = (1, 3, 5, 10)
MAIN_HORIZON = 3
HURDLES = (0.06, 0.08, 0.10, 0.12, 0.15)
# Expected annual return minus the required return, highest bound first.
THRESHOLDS = ((0.06, "Strong Buy"), (0.02, "Buy"), (-0.02, "Hold"), (-0.06, "Avoid"))


def rating_for(gap: float) -> str:
    """Rating for expected minus required return, by THRESHOLDS (each bound inclusive)."""
    for bound, name in THRESHOLDS:
        if gap >= bound:
            return name
    return "Strong Avoid"


def _parse(scenarios, block):
    if not isinstance(scenarios, dict):
        raise ValueError("No scenarios object.")
    basis = scenarios.get("earnings_basis", "reported")
    if basis == "normal_margin":
        try:
            margin = float(scenarios["normal_net_margin"])
        except (KeyError, TypeError, ValueError):
            raise ValueError("earnings_basis is normal_margin but normal_net_margin is missing.")
        earnings = block["revenue_per_share"] * margin if block["revenue_per_share"] else None
    else:
        earnings = block["reported_earnings_per_share"]
    if earnings is None or earnings <= 0:
        raise ValueError("Earnings on this basis are zero, negative or missing. Use earnings_basis normal_margin with a positive normal_net_margin.")
    cases = []
    for case in scenarios.get("cases") or []:
        try:
            item = (case.get("name"), float(case["weight"]), float(case["earnings_growth"]),
                    float(case["return_on_new_investment"]), float(case["advantage_years"]))
        except (KeyError, TypeError, ValueError):
            raise ValueError("Each case needs numeric earnings_growth, return_on_new_investment, advantage_years and weight.")
        if item[2] <= -1 or item[3] <= 0 or not 0 <= item[4] <= 100 or item[1] < 0:
            raise ValueError("A case has a value out of range.")
        cases.append(item)
    if not cases or sum(c[1] for c in cases) <= 0:
        raise ValueError("No usable cases.")
    return basis, earnings, cases


def _expected(price: float, earnings: float, cases, k: float, horizon: int) -> float:
    total = sum(c[1] for c in cases)
    return sum(w * model.three_year_return(price / earnings, g, roi, years, k, horizon)["annual_return"]
               for _, w, g, roi, years in cases) / total


def _price_where(target: float, earnings: float, cases, k: float, horizon: int):
    """The share price at which the expected return equals `target`. A higher price means a lower return."""
    low, high = earnings * 0.5, earnings * 2000
    if _expected(low, earnings, cases, k, horizon) < target or _expected(high, earnings, cases, k, horizon) > target:
        return None
    for _ in range(60):
        mid = (low + high) / 2
        low, high = (mid, high) if _expected(mid, earnings, cases, k, horizon) > target else (low, mid)
    return round((low + high) / 2, 2)


def evaluate(scenarios, evidence: dict, required_return: float | None = None) -> dict:
    """Returns the calculated block, or {"error": ...} when the cases cannot be used.
    `required_return` overrides the one in the evidence file, to test other calibrations."""
    block = evidence.get("multiple_model")
    if not block:
        return {"error": "The evidence file has no multiple model (no price or share count)."}
    try:
        basis, earnings, cases = _parse(scenarios, block)
    except ValueError as exc:
        return {"error": str(exc)}
    k, price = required_return or block["required_return"], block["share_price_usd"]
    pe = price / earnings
    detail = []
    for name, weight, g, roi, years in cases:
        out = model.three_year_return(pe, g, roi, years, k, MAIN_HORIZON)
        detail.append({"name": name, "weight": weight, "earnings_growth": g, "return_on_new_investment": roi, "advantage_years": years,
                       "years_the_price_pays_for_at_this_growth_and_return": model.implied_years(pe, g, roi, k),
                       "multiple_these_drivers_justify_today": out["warranted_multiple_today"],
                       "multiple_in_three_years": out["ending_multiple_of_earnings"], "annual_return": out["annual_return"]})
    by_horizon = {}
    for horizon in HORIZONS:
        expected = _expected(price, earnings, cases, k, horizon)
        by_horizon[f"{horizon}_year"] = {
            "expected_annual_return": round(expected, 4), "minus_required_return": round(expected - k, 4), "rating": rating_for(expected - k),
            "clears_investor_hurdle": {f"{int(h * 100)}pct": expected >= h for h in HURDLES}}
    by_horizon["1_year"]["caution"] = "Assumes the price reaches the value these cases imply within one year. Over so short a period prices are driven mostly by news and sentiment, which this analysis does not cover. Treat as indicative only."
    main = by_horizon[f"{MAIN_HORIZON}_year"]
    return {
        "earnings_basis": basis, "earnings_per_share_used": round(earnings, 4), "multiple_of_those_earnings_today": round(pe, 2),
        "required_return": k, "steady_state_multiple": round(1 / k, 1), "cases": detail,
        "expected_annual_return": main["expected_annual_return"], "expected_return_minus_required": main["minus_required_return"],
        "rating": main["rating"], "rating_horizon_years": MAIN_HORIZON,
        "by_holding_period": by_horizon,
        "price_levels_for_a_three_year_hold": {
            "buy_below": _price_where(k + 0.02, earnings, cases, k, MAIN_HORIZON),
            "priced_about_right_at": _price_where(k, earnings, cases, k, MAIN_HORIZON),
            "avoid_above": _price_where(k - 0.02, earnings, cases, k, MAIN_HORIZON),
            "share_price_today": price},
        "rating_rule": "Expected annual return minus this company's required return: +6 points or more Strong Buy, +2 Buy, within 2 either way Hold, -2 Avoid, -6 or worse Strong Avoid.",
    }
