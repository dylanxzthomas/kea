"""Shape a company's figures into the evidence an analyst argues from.

Pure functions over plain rows: no storage, network or model calls. The
caller supplies annual rows (oldest first) and the latest balance-sheet
items; this module calculates every ratio, the valuation and the
multiple-model tables, so no model does arithmetic.

An annual row is a dict with any of: revenue, gross_profit,
research_and_development, operating_income, net_income, eps_diluted,
diluted_shares, operating_cash_flow, capital_expenditure,
depreciation_and_amortization, stock_based_compensation, buybacks,
dividends_paid, total_assets, total_liabilities, equity, long_term_debt,
current_debt, receivables, inventory, plus fiscal_year_end. Missing values
are None.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import risk, value_model

GROWTH_GRID = (0.04, 0.06, 0.08, 0.10, 0.12, 0.15, 0.20, 0.25, 0.30)
RETURN_GRID = (0.12, 0.20, 0.35, 0.50)


def _ratio(a, b):
    return None if a is None or b in (None, 0) else round(a / b, 4)


def _cagr(first, last, years):
    if first is None or last is None or first <= 0 or last <= 0 or years <= 0:
        return None
    return round((last / first) ** (1 / years) - 1, 4)


def annual_ratios(annual: list[dict]) -> list[dict]:
    """One row of calculated ratios per annual row."""
    out, prev = [], None
    for row in annual:
        get = row.get
        rev, ni, ocf, capex, sbc = get("revenue"), get("net_income"), get("operating_cash_flow"), get("capital_expenditure"), get("stock_based_compensation")
        fcf = None if ocf is None or capex is None else ocf - capex
        debt = None if get("long_term_debt") is None and get("current_debt") is None else (get("long_term_debt") or 0) + (get("current_debt") or 0)
        equity = get("equity")
        payout = None if get("buybacks") is None and get("dividends_paid") is None else (get("buybacks") or 0) + (get("dividends_paid") or 0)
        out.append({
            "fiscal_year_end": get("fiscal_year_end"),
            "revenue_growth": _ratio(rev - prev["revenue"], prev["revenue"]) if prev and rev is not None and prev.get("revenue") else None,
            "gross_margin": _ratio(get("gross_profit"), rev),
            "operating_margin": _ratio(get("operating_income"), rev),
            "net_margin": _ratio(ni, rev),
            "research_and_development_over_revenue": _ratio(get("research_and_development"), rev),
            "stock_based_compensation_over_revenue": _ratio(sbc, rev),
            "cash_conversion_ocf_over_net_income": _ratio(ocf, ni) if ni and ni > 0 else None,
            "free_cash_flow": fcf,
            "free_cash_flow_after_stock_based_compensation": None if fcf is None or sbc is None else fcf - sbc,
            "capex_over_revenue": _ratio(capex, rev),
            "capex_over_depreciation": _ratio(capex, get("depreciation_and_amortization")),
            "return_on_equity": _ratio(ni, equity) if equity and equity > 0 else None,
            "liabilities_over_assets": _ratio(get("total_liabilities"), get("total_assets")),
            "total_debt": debt,
            "receivables_over_revenue": _ratio(get("receivables"), rev),
            "inventory_over_revenue": _ratio(get("inventory"), rev),
            "diluted_share_count_change": _ratio(get("diluted_shares") - prev["diluted_shares"], prev["diluted_shares"])
            if prev and get("diluted_shares") and prev.get("diluted_shares") else None,
            "buybacks_plus_dividends": payout,
        })
        prev = row
    return out


def valuation(share_price: float | None, annual: list[dict], ratios: list[dict], *, shares: float | None,
              trailing: dict | None = None, balance: dict | None = None) -> dict | None:
    """Market value, multiples, yields and per-share figures.

    `shares` is the latest diluted share count, or shares outstanding when no
    diluted count is reported. `trailing` may hold trailing-twelve-month
    revenue and eps_diluted. `balance` holds the latest cash,
    short_term_investments, long_term_debt, current_debt and equity.
    """
    if share_price is None or share_price <= 0 or not annual:
        return None
    if not shares:
        return {"share_price_usd": share_price, "note": "No share count in the record, so no market value or multiples."}
    last, ratio = annual[-1], ratios[-1]
    trailing, balance = trailing or {}, balance or {}
    cap = share_price * shares
    debt = None if balance.get("long_term_debt") is None and balance.get("current_debt") is None \
        else (balance.get("long_term_debt") or 0) + (balance.get("current_debt") or 0)
    liquid = (balance.get("cash") or 0) + (balance.get("short_term_investments") or 0)
    enterprise = None if debt is None else cap + debt - liquid
    fcf, fcf_after = ratio["free_cash_flow"], ratio["free_cash_flow_after_stock_based_compensation"]
    eps = trailing.get("eps_diluted") or last.get("eps_diluted")
    revenue = trailing.get("revenue") or last.get("revenue")
    per_share = {}
    for label, total in (("earnings_per_share", eps * shares if eps else None), ("free_cash_flow_per_share", fcf),
                         ("free_cash_flow_after_stock_pay_per_share", fcf_after), ("revenue_per_share", revenue),
                         ("book_value_per_share", balance.get("equity"))):
        value = None if total is None else round(total / shares, 4)
        per_share[label] = {"value": value, "multiple": _ratio(share_price, value) if value and value > 0 else None}
    span = len(annual) - 1
    five = min(5, span)
    return {
        "share_price_usd": share_price, "shares_used": shares, "market_value": round(cap),
        "total_debt_latest": debt, "cash_and_short_term_investments_latest": liquid,
        "enterprise_value": None if enterprise is None else round(enterprise),
        "debt_caveat": "Debt uses the standard long-term and current debt tags only. It can understate debt for lenders and "
                       "companies with a finance arm, which also makes enterprise value unreliable for them.",
        "per_share": per_share,
        "free_cash_flow_yield": _ratio(fcf, cap), "free_cash_flow_after_stock_pay_yield": _ratio(fcf_after, cap),
        "earnings_yield": _ratio(last.get("net_income"), cap), "dividend_yield": _ratio(last.get("dividends_paid"), cap) or 0.0,
        "buyback_and_dividend_yield": _ratio(ratio["buybacks_plus_dividends"], cap),
        "growth_delivered": {
            f"revenue_annual_growth_last_{five}_years": _cagr(annual[-1 - five].get("revenue"), last.get("revenue"), five) if five else None,
            f"net_income_annual_growth_last_{five}_years": _cagr(annual[-1 - five].get("net_income"), last.get("net_income"), five) if five else None,
            f"revenue_annual_growth_last_{span}_years": _cagr(annual[0].get("revenue"), last.get("revenue"), span) if span else None,
        },
    }


def company_risk(annual: list[dict], ratios: list[dict], is_lender: bool = False) -> dict:
    """The risk premium for a company, from its annual rows and ratios."""
    return risk.risk_premium(
        [row.get("net_income") for row in annual], [r["operating_margin"] for r in ratios], [r["revenue_growth"] for r in ratios],
        total_debt=ratios[-1]["total_debt"] if ratios else None,
        operating_income=annual[-1].get("operating_income") if annual else None, is_lender=is_lender)


def multiple_model(valuation_block: dict | None, annual: list[dict], ratios: list[dict], *, market_multiple: float,
                   is_lender: bool = False, market_advantage_years: float = 20, base_rates: dict | None = None) -> dict | None:
    """Everything the analyst needs to argue durability against the price.

    Returns the company's required return, the steady-state multiple, and how
    many years of advantage today's price pays for across a grid of growth
    rates and returns on new investment. None when there is no price or share
    count.
    """
    if not valuation_block or "per_share" not in valuation_block:
        return None
    market_return = risk.market_required_return(market_multiple, advantage_years=market_advantage_years)
    premium = company_risk(annual, ratios, is_lender)
    required = round(market_return + premium["premium"], 4)
    price = valuation_block["share_price_usd"]
    earnings = valuation_block["per_share"]["earnings_per_share"]["value"]
    multiple = round(price / earnings, 2) if earnings and earnings > 0 else None
    table = None
    if multiple:
        table = {growth: {roi: value_model.implied_years(multiple, growth, roi, required) for roi in RETURN_GRID} for growth in GROWTH_GRID}
    return {
        "required_return": required, "market_required_return": market_return, "risk_adjustment": premium,
        "steady_state_multiple": round(1 / required, 1), "share_price_usd": price,
        "reported_earnings_per_share": earnings if earnings and earnings > 0 else None,
        "revenue_per_share": valuation_block["per_share"]["revenue_per_share"]["value"],
        "multiple_of_reported_earnings_today": multiple,
        "years_of_advantage_the_price_pays_for": table,
        "us_market_for_comparison": {"multiple": market_multiple, "years_of_advantage_paid_for": market_advantage_years},
        "this_company_record": {
            "return_on_equity_by_year": {r["fiscal_year_end"]: r["return_on_equity"] for r in ratios[-6:]},
            "net_margin_by_year": {r["fiscal_year_end"]: r["net_margin"] for r in ratios[-6:]},
            "growth_delivered": valuation_block.get("growth_delivered"),
            "years_of_positive_net_income": sum(1 for row in annual if row.get("net_income") and row["net_income"] > 0),
        },
        "base_rates": base_rates,
    }
