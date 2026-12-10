"""Turn an analyst's stated cases into returns, ratings and price levels.

The analyst argues, for a bear, base and bull case, the earnings growth, the
return on new investment and how many years the advantage lasts. This module
does the arithmetic: the return for each holding period, a rating against
the company's required return, whether the stock clears a range of investor
target returns, and the prices at which the rating would change.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import value_model

HOLDING_YEARS = (1, 3, 5, 10)
HEADLINE_YEARS = 3
INVESTOR_TARGETS = (0.06, 0.08, 0.10, 0.12, 0.15)
RATINGS = ("Strong Avoid", "Avoid", "Hold", "Buy", "Strong Buy")
# Expected annual return minus the required return, highest bound first.
THRESHOLDS = ((0.06, "Strong Buy"), (0.02, "Buy"), (-0.02, "Hold"), (-0.06, "Avoid"))
ONE_YEAR_CAUTION = ("Assumes the price reaches the value these cases imply within one year. Over so short a period "
                    "prices are driven mostly by news and sentiment, which this analysis does not cover.")


class CaseError(ValueError):
    """The stated cases cannot be turned into a rating. The message says why."""


def rating_for(gap: float) -> str:
    """Rating for expected minus required return, by THRESHOLDS (each bound inclusive)."""
    for bound, name in THRESHOLDS:
        if gap >= bound:
            return name
    return "Strong Avoid"


def _earnings_per_share(scenarios: dict, reported_earnings_per_share, revenue_per_share) -> tuple[str, float]:
    basis = scenarios.get("earnings_basis", "reported")
    if basis == "normal_margin":
        try:
            margin = float(scenarios["normal_net_margin"])
        except (KeyError, TypeError, ValueError):
            raise CaseError("earnings_basis is normal_margin but normal_net_margin is missing.") from None
        earnings = revenue_per_share * margin if revenue_per_share else None
    elif basis == "reported":
        earnings = reported_earnings_per_share
    else:
        raise CaseError(f"Unknown earnings_basis {basis!r}.")
    if earnings is None or earnings <= 0:
        raise CaseError("Earnings on this basis are zero, negative or missing. Use normal_margin with a positive normal_net_margin.")
    return basis, earnings


def _cases(scenarios: dict) -> list[tuple]:
    out = []
    for case in scenarios.get("cases") or []:
        try:
            item = (case.get("name"), float(case["weight"]), float(case["earnings_growth"]),
                    float(case["return_on_new_investment"]), float(case["advantage_years"]))
        except (AttributeError, KeyError, TypeError, ValueError):
            raise CaseError("Each case needs numeric weight, earnings_growth, return_on_new_investment and advantage_years.") from None
        if item[2] <= -1 or item[3] <= 0 or not 0 <= item[4] <= 100 or item[1] < 0:
            raise CaseError("A case has a value out of range.")
        out.append(item)
    if not out or sum(c[1] for c in out) <= 0:
        raise CaseError("No usable cases.")
    return out


def expected_return(price: float, earnings: float, cases: list[tuple], required_return: float, holding_years: int) -> float:
    """Weight-averaged annual return over `holding_years` across (name, weight, growth, roi, years) cases."""
    total = sum(c[1] for c in cases)
    return sum(weight * value_model.holding_return(price / earnings, growth, roi, years, required_return, holding_years)["annual_return"]
               for _, weight, growth, roi, years in cases) / total


def price_where(target: float, earnings: float, cases: list[tuple], required_return: float, holding_years: int) -> float | None:
    """Share price at which the expected return equals `target`. A higher price means a lower return."""
    low, high = earnings * 0.5, earnings * 2000
    if (expected_return(low, earnings, cases, required_return, holding_years) < target
            or expected_return(high, earnings, cases, required_return, holding_years) > target):
        return None
    for _ in range(60):
        mid = (low + high) / 2
        if expected_return(mid, earnings, cases, required_return, holding_years) > target:
            low = mid
        else:
            high = mid
    return round((low + high) / 2, 2)


def evaluate(scenarios: dict, *, share_price: float, required_return: float,
             reported_earnings_per_share: float | None, revenue_per_share: float | None) -> dict:
    """Calculate everything that follows from a set of stated cases.

    Raises CaseError when the cases cannot be used.
    """
    if not isinstance(scenarios, dict):
        raise CaseError("No scenarios object.")
    if share_price is None or share_price <= 0 or required_return <= 0:
        raise CaseError("A share price and a required return are needed.")
    basis, earnings = _earnings_per_share(scenarios, reported_earnings_per_share, revenue_per_share)
    cases = _cases(scenarios)
    multiple = share_price / earnings
    detail = []
    for name, weight, growth, roi, years in cases:
        out = value_model.holding_return(multiple, growth, roi, years, required_return, HEADLINE_YEARS)
        detail.append({
            "name": name, "weight": weight, "earnings_growth": growth, "return_on_new_investment": roi, "advantage_years": years,
            "years_the_price_pays_for": value_model.implied_years(multiple, growth, roi, required_return),
            "multiple_these_drivers_justify_today": out["warranted_multiple_today"],
            "multiple_at_end_of_hold": out["ending_multiple"], "annual_return": out["annual_return"],
            # What today's price offers a year if this case alone holds; no required return assumed.
            "implied_return": value_model.implied_return(multiple, [(1.0, growth, roi, years)])})
    by_period = {}
    for holding in HOLDING_YEARS:
        expected = expected_return(share_price, earnings, cases, required_return, holding)
        by_period[holding] = {
            "expected_annual_return": round(expected, 4), "minus_required_return": round(expected - required_return, 4),
            "rating": rating_for(expected - required_return),
            "clears_investor_target": {target: expected >= target for target in INVESTOR_TARGETS}}
    by_period[1]["caution"] = ONE_YEAR_CAUTION
    headline = by_period[HEADLINE_YEARS]
    # The implied return takes no required return, so the gap below moves point for point with
    # whatever return a reader requires. Rank companies on this gap. The holding-period returns
    # above assume the price reaches the cases' value within the period and swing far more.
    weighted = [(weight, growth, roi, years) for _, weight, growth, roi, years in cases]
    total_weight = sum(c[0] for c in weighted)

    def value_at(rate: float) -> float:
        return round(earnings * sum(w * value_model.warranted_multiple(g, roi, years, rate) for w, g, roi, years in weighted) / total_weight, 2)

    implied = value_model.implied_return(multiple, weighted)
    return {
        "implied_annual_return": implied,
        "implied_minus_required": None if implied is None else round(implied - required_return, 4),
        "clears_investor_target_by_implied_return": None if implied is None else {target: implied >= target for target in INVESTOR_TARGETS},
        "price_that_offers": {
            "what_this_is": "The share price at which the cases would offer each yearly return. No holding period is assumed.",
            "required_return_plus_two_points": value_at(required_return + 0.02),
            "required_return": value_at(required_return),
            "required_return_minus_two_points": value_at(max(required_return - 0.02, 0.005)),
            "investor_targets": {target: value_at(target) for target in INVESTOR_TARGETS}},
        "earnings_basis": basis, "earnings_per_share_used": round(earnings, 4), "multiple_today": round(multiple, 2),
        "required_return": required_return, "steady_state_multiple": round(1 / required_return, 1),
        "cases": detail, "rating": headline["rating"], "rating_holding_years": HEADLINE_YEARS,
        "expected_annual_return": headline["expected_annual_return"],
        "by_holding_years": by_period,
        "price_levels": {
            "holding_years": HEADLINE_YEARS,
            "buy_below": price_where(required_return + 0.02, earnings, cases, required_return, HEADLINE_YEARS),
            "priced_about_right_at": price_where(required_return, earnings, cases, required_return, HEADLINE_YEARS),
            "avoid_above": price_where(required_return - 0.02, earnings, cases, required_return, HEADLINE_YEARS),
            "share_price": share_price},
    }
