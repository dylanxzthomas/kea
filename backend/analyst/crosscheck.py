"""Valuation cross-checks beside the published multiple model (docs/ANALYST-EXTENSIONS.md, item 1).

Pure code, no model calls. From a company's evidence file and its published memo:

* Reverse DCF: the constant yearly free-cash-flow growth over ten years, followed by 2.5%
  terminal growth, that makes the present value of free cash flow equal to today's market value
  plus net debt (minus net cash), discounted at the memo's required return. Free cash flow is
  operating cash flow minus capital expenditure for the latest fiscal year. With zero or
  negative free cash flow there is no solution and none is forced.
* Owner-earnings yield: (free cash flow minus stock-based compensation) / market value.
* A comparison with the memo: does the cash-flow check point the same way as the call?

The multiple model stays the published basis. A disagreement is reported, not resolved here.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import json
from pathlib import Path

EVIDENCE_DIR = Path(__file__).resolve().parent / "pipeline" / "assets" / "evidence"
YEARS = 10
TERMINAL_GROWTH = 0.025
# A call is "cheap" or "rich" only beyond these bands; inside them it is "fair".
MULTIPLE_BAND = 0.005      # implied minus required return, in return points
GROWTH_BAND = 0.02         # base-case growth minus the growth the price needs


def present_value(fcf: float, growth: float, rate: float, *, years: int = YEARS, terminal: float = TERMINAL_GROWTH) -> float:
    """Value today of `fcf` growing at `growth` for `years`, then at `terminal` forever."""
    if rate <= terminal:
        raise ValueError("The discount rate must exceed terminal growth.")
    value, flow = 0.0, fcf
    for year in range(1, years + 1):
        flow *= 1 + growth
        value += flow / (1 + rate) ** year
    value += flow * (1 + terminal) / (rate - terminal) / (1 + rate) ** years
    return value


def implied_growth(target: float, fcf: float, rate: float, *, years: int = YEARS, terminal: float = TERMINAL_GROWTH,
                   low: float = -0.5, high: float = 1.5) -> float | None:
    """The growth that makes present_value equal `target`, by bisection. None when no growth in
    [low, high] fits, or when free cash flow or the target is not positive."""
    if fcf is None or target is None or fcf <= 0 or target <= 0 or rate <= terminal:
        return None
    f_low = present_value(fcf, low, rate, years=years, terminal=terminal) - target
    f_high = present_value(fcf, high, rate, years=years, terminal=terminal) - target
    if f_low > 0 or f_high < 0:
        return None
    for _ in range(200):
        mid = (low + high) / 2
        if present_value(fcf, mid, rate, years=years, terminal=terminal) > target:
            high = mid
        else:
            low = mid
        if high - low < 1e-7:
            break
    return round((low + high) / 2, 4)


def _value(item):
    return item.get("value") if isinstance(item, dict) else item


def inputs_from_evidence(evidence: dict, share_price: float | None) -> dict:
    """The figures the checks use, each with its period. Missing figures stay None."""
    annual = evidence.get("annual_figures") or []
    last = annual[-1] if annual else {}
    balance = evidence.get("latest_balance_sheet_items") or {}
    valuation = evidence.get("valuation_calculated_by_code") or {}
    shares = valuation.get("diluted_shares_used") or last.get("diluted_shares") or _value(balance.get("shares_outstanding"))
    ocf, capex, sbc = last.get("operating_cash_flow"), last.get("capital_expenditure"), last.get("stock_based_compensation")
    fcf = None if ocf is None or capex is None else ocf - abs(capex)
    debt_parts = [_value(balance.get(k)) for k in ("long_term_debt", "current_debt")]
    cash_parts = [_value(balance.get(k)) for k in ("cash", "short_term_investments")]
    debt = None if all(v is None for v in debt_parts) else sum(v or 0 for v in debt_parts)
    cash = None if all(v is None for v in cash_parts) else sum(v or 0 for v in cash_parts)
    market_value = share_price * shares if share_price and shares else None
    return {
        "fiscal_year_end": last.get("fiscal_year_end"),
        "operating_cash_flow": ocf, "capital_expenditure": capex, "free_cash_flow": fcf,
        "stock_based_compensation": sbc, "shares": shares, "share_price": share_price,
        "market_value": None if market_value is None else round(market_value),
        "total_debt": debt, "cash_and_short_term_investments": cash,
        "net_debt": None if debt is None and cash is None else (debt or 0) - (cash or 0),
        "balance_sheet_as_of": balance["cash"].get("as_of") if isinstance(balance.get("cash"), dict) else None,
    }


def _base_growth(memo: dict) -> float | None:
    cases = memo.get("cases") or []
    base = next((c for c in cases if str(c.get("name", "")).lower() == "base"), None)
    return None if base is None else base.get("earnings_growth")


def _class_multiple(gap: float | None) -> str | None:
    if gap is None:
        return None
    return "cheap" if gap > MULTIPLE_BAND else "rich" if gap < -MULTIPLE_BAND else "fair"


def _class_growth(base: float | None, needed: float | None) -> str | None:
    if base is None or needed is None:
        return None
    edge = base - needed
    return "cheap" if edge > GROWTH_BAND else "rich" if edge < -GROWTH_BAND else "fair"


WORDS = {"cheap": "cheap", "fair": "roughly fairly priced", "rich": "expensive"}


def cross_checks(memo: dict, evidence: dict | None) -> dict | None:
    """The cross_checks block for a memo, or None without evidence."""
    if not evidence:
        return None
    rate = memo.get("required_return")
    inputs = inputs_from_evidence(evidence, memo.get("share_price"))
    fcf, market = inputs["free_cash_flow"], inputs["market_value"]
    target = None if market is None else market + (inputs["net_debt"] or 0)
    needed = implied_growth(target, fcf, rate) if rate else None
    owner = None
    if fcf is not None and inputs["stock_based_compensation"] is not None and market:
        owner = round((fcf - inputs["stock_based_compensation"]) / market, 4)
    base = _base_growth(memo)
    implied = memo.get("implied_annual_return")
    multiple_view = _class_multiple(None if implied is None or rate is None else implied - rate)
    cash_view = _class_growth(base, needed)
    agrees = None if multiple_view is None or cash_view is None else not ({multiple_view, cash_view} == {"cheap", "rich"})
    return {"reverse_dcf_growth": needed, "fcf_used": fcf, "owner_earnings_yield": owner, "required_return": rate,
            "base_case_growth": base, "agrees": agrees, "multiple_view": multiple_view, "cash_flow_view": cash_view,
            "note": note(needed, base, owner, rate, fcf, multiple_view, cash_view, agrees),
            "inputs": {**inputs, "target_value": None if target is None else round(target),
                       "years": YEARS, "terminal_growth": TERMINAL_GROWTH}}


def _pct(value: float) -> str:
    return f"{value * 100:.0f}%" if abs(value) >= 0.095 else f"{value * 100:.1f}%"


def note(needed, base, owner, rate, fcf, multiple_view, cash_view, agrees) -> str:
    """One sentence in Kea's voice. Figures only from the check itself."""
    if fcf is None:
        return "I can't run the cash-flow check: the filings I have don't give both operating cash flow and capital spending."
    if fcf <= 0:
        return "The cash-flow check doesn't apply here: free cash flow was negative last year, so no growth rate makes today's price add up."
    if needed is None:
        return "The cash-flow check found no growth rate between -50% and 150% a year that justifies today's price, so I set it aside."
    lead = f"The price needs about {_pct(needed)} a year of free-cash-flow growth for ten years"
    if base is None or cash_view is None:
        return lead + "."
    lead += f"; my base case assumes {_pct(base)} earnings growth"
    if agrees is False:
        return lead + f", so this check says {WORDS[cash_view]} while my call says {WORDS[multiple_view]}. I hold conviction lower for that."
    if cash_view == multiple_view:
        return lead + f", so both models say the stock looks {WORDS[cash_view]}."
    return lead + f", so the cash-flow check reads {WORDS[cash_view]} and the call reads {WORDS[multiple_view]}: close, not opposed."


def evidence_for(cik: str | None, *, directory: Path = EVIDENCE_DIR) -> dict | None:
    """Load the pipeline's evidence file for a CIK (zero-padded to 10 digits); None if absent or unreadable."""
    if not cik:
        return None
    path = directory / f"{str(cik).zfill(10)}.json"
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return None


def attach(memo: dict | None, *, directory: Path = EVIDENCE_DIR) -> dict | None:
    """Return the memo with `cross_checks` added (a copy; the stored memo is not changed)."""
    if not memo:
        return memo
    try:
        checks = cross_checks(memo, evidence_for(memo.get("cik"), directory=directory))
    except (ValueError, TypeError, ZeroDivisionError):
        checks = None
    return {**memo, "cross_checks": checks} if checks else memo
