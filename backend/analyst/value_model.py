"""What a price-earnings multiple means: the value-driver model.

A multiple is shorthand for three things: how fast earnings grow, what return
the company earns on the money it reinvests to get that growth, and how many
years it can keep doing so before competition wears the advantage away. After
that the company is worth its earnings capitalised at the required return,
the steady-state multiple.

Sources: Miller and Modigliani (1961); Mauboussin and Callahan, "What Does a
Price-Earnings Multiple Mean?" (2014); Koller, Goedhart and Wessels,
"Valuation"; the justified price-earnings ratio in Damodaran and the CFA
curriculum.

Design: docs/design/analyst.md
"""
from __future__ import annotations

MAX_YEARS = 60


def reinvestment_rate(growth: float, return_on_new_investment: float) -> float:
    """Share of earnings that must be reinvested to fund `growth`.

    Above 1 means growth outruns what the business earns on new money, so it
    needs outside capital. Growth has to be paid for.
    """
    if return_on_new_investment <= 0:
        return 1.0
    return max(growth / return_on_new_investment, 0.0)


def warranted_multiple(growth: float, return_on_new_investment: float, years: float, required_return: float) -> float:
    """Price over current earnings that these drivers justify.

    For `years` years earnings grow at `growth` and the company pays out what
    it does not need to reinvest. After that earnings are flat and worth
    1 / required_return times. The first year's growth is already funded by
    money the company has spent, so a buyer does not pay for it again.
    Fractional years are interpolated.
    """
    if required_return <= 0:
        raise ValueError("required_return must be positive")
    if years <= 0:
        return 1 / required_return
    reinvest = reinvestment_rate(growth, return_on_new_investment)

    def at(n: int) -> float:
        total, earnings = 0.0, 1.0
        for t in range(1, n + 1):
            earnings *= 1 + growth
            # Money reinvested in a year buys the next year's growth, so the last
            # year of the advantage reinvests nothing.
            payout = 1.0 if t == n else 1 - reinvest
            total += earnings * payout / (1 + required_return) ** t
        return total + earnings / required_return / (1 + required_return) ** n

    whole = int(years)
    low = at(whole)
    part = years - whole
    return low if part == 0 else low + part * (at(whole + 1) - low)


def implied_years(multiple: float, growth: float, return_on_new_investment: float, required_return: float) -> float | str:
    """Years of advantage a multiple is paying for at this growth and return.

    Returns a number, or a short explanation when the question has no numeric
    answer.
    """
    steady = 1 / required_return
    if multiple <= steady:
        return "none: the price is at or below steady-state value, so it pays for no growth at all"
    if return_on_new_investment <= required_return or growth <= 0:
        return "never: growth at this return adds no value, so no number of years justifies the price"
    previous = steady
    for n in range(1, MAX_YEARS + 1):
        current = warranted_multiple(growth, return_on_new_investment, n, required_return)
        if current >= multiple:
            return round(n - 1 + (multiple - previous) / (current - previous), 1)
        previous = current
    return f"more than {MAX_YEARS}"


def holding_return(multiple_today: float, growth: float, return_on_new_investment: float, years: float,
                   required_return: float, holding_years: int) -> dict:
    """Annual return from today's price over `holding_years`.

    Assumes the drivers turn out as stated and that at the end the stock is
    priced for the advantage years then remaining. A stock bought at exactly
    its warranted multiple returns the required return for any holding period.
    """
    if multiple_today <= 0:
        raise ValueError("multiple_today must be positive")
    reinvest = reinvestment_rate(growth, return_on_new_investment)
    earnings, cash = 1.0, []
    for t in range(1, holding_years + 1):
        growing = t <= years
        if growing:
            earnings *= 1 + growth
        funds_more_growth = t + 1 <= years
        cash.append(earnings * ((1 - reinvest) if funds_more_growth else 1.0))
    ending_multiple = warranted_multiple(growth, return_on_new_investment, max(years - holding_years, 0), required_return)
    ending_value = earnings * ending_multiple

    def present(rate: float) -> float:
        return sum(c / (1 + rate) ** (i + 1) for i, c in enumerate(cash)) + ending_value / (1 + rate) ** holding_years

    low, high = -0.95, 5.0
    for _ in range(100):
        mid = (low + high) / 2
        if present(mid) > multiple_today:
            low = mid
        else:
            high = mid
    return {
        "annual_return": round((low + high) / 2, 4),
        "ending_multiple": round(ending_multiple, 2),
        "warranted_multiple_today": round(warranted_multiple(growth, return_on_new_investment, years, required_return), 2),
    }


def implied_return(multiple_today: float, cases: list[tuple]) -> float | None:
    """The annual return today's price offers if the cases hold, with no required return assumed.

    `cases` are (weight, growth, return_on_new_investment, advantage_years).
    It is the discount rate at which the probability-weighted value of the
    cases equals the price: the same idea as a bond's yield. Because no
    required return goes in, a reader can compare it with any return they
    require, and a change in that requirement moves the gap by exactly the
    same amount.

    Returns None when no rate between 0.1% and 200% a year fits.
    """
    if multiple_today <= 0 or not cases:
        return None
    total = sum(c[0] for c in cases)
    if total <= 0:
        return None

    def gap(rate: float) -> float:
        return sum(w * warranted_multiple(g, roi, years, rate) for w, g, roi, years in cases) / total - multiple_today

    low, high = 0.001, 2.0
    if gap(low) < 0 or gap(high) > 0:
        return None
    for _ in range(100):
        mid = (low + high) / 2
        if gap(mid) > 0:
            low = mid
        else:
            high = mid
    return round((low + high) / 2, 4)
