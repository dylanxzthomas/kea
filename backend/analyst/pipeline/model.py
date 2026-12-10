"""Ported from analyst-lab/model.py (November 2026) for the backend analyst job.

What a multiple means: the value-driver model.

A price-earnings multiple is shorthand for a view about three things: how fast
earnings grow, what return the company earns on the money it reinvests to get
that growth, and how many years it can keep doing so before competition wears
the advantage away. After that the company is worth its earnings capitalised
at the required return, the "steady-state" multiple.

This follows Miller and Modigliani (1961), Mauboussin and Callahan, "What Does
a Price-Earnings Multiple Mean?" (2014), Koller et al., "Valuation", and the
justified price-earnings ratio in Damodaran and the CFA curriculum. All of the
arithmetic lives here so no model has to guess a multiple.

Design: docs/design/analyst.md
"""
from __future__ import annotations

MAX_YEARS = 60


def warranted_pe(growth: float, return_on_new_investment: float, years: float, required_return: float) -> float:
    """Price over current earnings that these drivers justify.

    For `years` years earnings grow at `growth`, and the company reinvests
    growth / return_on_new_investment of them to fund it, paying out the rest.
    After that earnings are flat and worth 1 / required_return times.
    Fractional years are interpolated.
    """
    if years <= 0:
        return 1 / required_return
    whole = int(years)
    part = years - whole

    def at(n: int) -> float:
        reinvest = max(growth / return_on_new_investment, 0.0) if return_on_new_investment > 0 else 1.0  # above 1 means growth needs outside money
        total, earnings = 0.0, 1.0
        for t in range(1, n + 1):
            earnings *= 1 + growth
            payout = 1.0 if t == n else 1 - reinvest   # the last year of the advantage funds no further growth
            total += earnings * payout / (1 + required_return) ** t
        return total + earnings / required_return / (1 + required_return) ** n

    low = at(whole)
    return low if part == 0 else low + part * (at(whole + 1) - low)


def implied_years(pe: float, growth: float, return_on_new_investment: float, required_return: float):
    """How many years of advantage today's multiple is paying for, at this growth and return.

    Returns a number of years, or a short text when the question has no answer.
    """
    steady = 1 / required_return
    if pe <= steady:
        return "none: the price is at or below steady-state value, so it pays for no growth at all"
    if return_on_new_investment <= required_return or growth <= 0:
        return "never: growth at this return adds no value, so no number of years justifies the price"
    previous = steady
    for n in range(1, MAX_YEARS + 1):
        current = warranted_pe(growth, return_on_new_investment, n, required_return)
        if current >= pe:
            return round(n - 1 + (pe - previous) / (current - previous), 1)
        previous = current
    return f"more than {MAX_YEARS}"


def three_year_return(pe_today: float, growth: float, return_on_new_investment: float, years: float,
                      required_return: float, horizon: int = 3) -> dict:
    """Annual return from today's price if the drivers turn out as stated and, in three
    years, the stock is priced for the advantage years that remain."""
    reinvest = max(growth / return_on_new_investment, 0.0) if return_on_new_investment > 0 else 1.0  # above 1 means growth needs outside money
    earnings, cash = 1.0, []
    for t in range(1, horizon + 1):
        growing = t <= years
        earnings *= (1 + growth) if growing else 1.0
        cash.append(earnings * ((1 - reinvest) if t + 1 <= years else 1.0))
    ending_pe = warranted_pe(growth, return_on_new_investment, max(years - horizon, 0), required_return)
    ending_value = earnings * ending_pe

    def present(rate: float) -> float:
        return sum(c / (1 + rate) ** (i + 1) for i, c in enumerate(cash)) + ending_value / (1 + rate) ** horizon

    low, high = -0.95, 5.0
    for _ in range(100):
        mid = (low + high) / 2
        low, high = (mid, high) if present(mid) > pe_today else (low, mid)
    return {"annual_return": round((low + high) / 2, 4), "ending_multiple_of_earnings": round(ending_pe, 2),
            "warranted_multiple_today": round(warranted_pe(growth, return_on_new_investment, years, required_return), 2)}
