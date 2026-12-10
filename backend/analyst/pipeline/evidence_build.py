"""Build an evidence file on demand for any U.S. SEC filer, so Kea can analyze companies outside
the 61 frozen test files.

Ported from analyst-lab/evidence.py (financials, derived, valuation) and analyst-lab/key.py
(risk_premium, multiple_model), November 2026. The lab read Kea's private SEC cache; this reads the
SEC's public companyfacts and submissions APIs instead (with SEC_USER_AGENT, through the pipeline's
own sec.gov fetcher, which keeps to the SEC's ten-requests-a-second rule). The arithmetic is the
lab's, unchanged. Blocks the lab drew from its thirty-company test set (base rates, how multiples
moved, the U.S. market's multiple) are copied from a frozen evidence file, since they are the
same in every file. No model is called.

A company qualifies if its filings give at least three fiscal years of revenue and net income,
four consecutive quarters, and there is a current price. Otherwise `EvidenceUnavailable` carries
the plain reason the owner sees.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from collections import defaultdict
from datetime import date
import json
import os
from pathlib import Path
import tempfile

from . import model
from .paths import ASSETS

REFUSAL = "Kea needs three years of filed results and a current price"
FROZEN_EVIDENCE = ASSETS / "evidence"
COMPANYFACTS = "https://data.sec.gov/api/xbrl/companyfacts/CIK{cik}.json"
SUBMISSIONS = "https://data.sec.gov/submissions/CIK{cik}.json"
REBUILD_DAYS = 7

# Label -> concepts tried in order (analyst-lab/evidence.py). The first concept with a value wins.
FLOWS = {
    "revenue": ["Revenues", "RevenueFromContractWithCustomerExcludingAssessedTax", "SalesRevenueNet",
                "RevenueFromContractWithCustomerIncludingAssessedTax", "RevenuesNetOfInterestExpense", "Revenue"],
    "gross_profit": ["GrossProfit"],
    "research_and_development": ["ResearchAndDevelopmentExpense"],
    "operating_income": ["OperatingIncomeLoss", "ProfitLossFromOperatingActivities"],
    "income_tax": ["IncomeTaxExpenseBenefit"],
    "net_income": ["NetIncomeLoss", "ProfitLoss"],
    "eps_diluted": ["EarningsPerShareDiluted"],
    "diluted_shares": ["WeightedAverageNumberOfDilutedSharesOutstanding", "AdjustedWeightedAverageShares"],
    "operating_cash_flow": ["NetCashProvidedByUsedInOperatingActivities", "CashFlowsFromUsedInOperatingActivities"],
    "capital_expenditure": ["PaymentsToAcquirePropertyPlantAndEquipment", "PaymentsToAcquireProductiveAssets",
                            "PaymentsToAcquirePropertyPlantAndEquipmentAndIntangibleAssets", "PaymentsToAcquireOtherPropertyPlantAndEquipment"],
    "depreciation_and_amortization": ["DepreciationDepletionAndAmortization"],
    "stock_based_compensation": ["ShareBasedCompensation"],
    "acquisitions": ["PaymentsToAcquireBusinessesNetOfCashAcquired"],
    "investing_cash_flow": ["NetCashProvidedByUsedInInvestingActivities", "CashFlowsFromUsedInInvestingActivities"],
    "financing_cash_flow": ["NetCashProvidedByUsedInFinancingActivities", "CashFlowsFromUsedInFinancingActivities"],
    "buybacks": ["PaymentsForRepurchaseOfCommonStock"],
    "dividends_paid": ["PaymentsOfDividends"],
    "dividends_per_share": ["CommonStockDividendsPerShareDeclared"],
}
STOCKS = {
    "total_assets": ["Assets"],
    "total_liabilities": ["Liabilities"],
    "equity": ["StockholdersEquity", "StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest",
               "EquityAttributableToOwnersOfParent", "Equity"],
    "cash": ["CashAndCashEquivalentsAtCarryingValue", "CashAndCashEquivalents"],
    "short_term_investments": ["MarketableSecuritiesCurrent", "ShortTermInvestments"],
    "long_term_debt": ["LongTermDebtNoncurrent", "LongTermDebt"],
    "current_debt": ["LongTermDebtCurrent", "DebtCurrent"],
    "receivables": ["AccountsReceivableNetCurrent"],
    "inventory": ["InventoryNet"],
    "goodwill": ["Goodwill"],
    "deferred_revenue_current": ["ContractWithCustomerLiabilityCurrent"],
    "shares_outstanding": ["CommonStockSharesOutstanding", "NumberOfSharesOutstanding", "EntityCommonStockSharesOutstanding"],
}
QUARTERLY = ("revenue", "gross_profit", "operating_income", "net_income", "eps_diluted", "diluted_shares")
ANNUAL_FORMS = ("10-K", "10-K/A", "20-F", "20-F/A", "40-F", "40-F/A")
MARKET = {"multiple": 25.4, "growth": 0.06, "return_on_new_investment": 0.18, "advantage_years": 20}
GROWTHS = (0.04, 0.06, 0.08, 0.10, 0.12, 0.15, 0.20, 0.25, 0.30)
RETURNS = (0.12, 0.20, 0.35, 0.50)


class EvidenceUnavailable(RuntimeError):
    """The company can't be analyzed; the message is safe to show the owner."""


def _days(start: str, end: str) -> int:
    return (date.fromisoformat(end) - date.fromisoformat(start)).days


def _num(text):
    try:
        return float(text)
    except (TypeError, ValueError):
        return None


def _ratio(a, b):
    return None if a is None or b in (None, 0) else round(a / b, 4)


def _cagr(first, last, years):
    if first is None or last is None or first <= 0 or last <= 0 or years <= 0:
        return None
    return round((last / first) ** (1 / years) - 1, 4)


# ---- figures (analyst-lab/evidence.py: financials, derived) --------------------------------

def financials(facts: dict) -> dict:
    """Annual, quarterly and balance-sheet series from companyfacts `facts`. Where a period was
    reported more than once, the latest filing wins, so recent years are on today's share basis."""
    annual: dict = defaultdict(dict)
    quarterly: dict = defaultdict(dict)
    instant: dict = defaultdict(dict)
    amended, year_ends = set(), set()
    for taxonomy in ("us-gaap", "ifrs-full", "dei"):
        for concept, body in (facts.get(taxonomy) or {}).items():
            flow = next((label for label, cs in FLOWS.items() if concept in cs), None)
            stock = next((label for label, cs in STOCKS.items() if concept in cs), None)
            if not flow and not stock:
                continue
            rank = (FLOWS.get(flow) or STOCKS.get(stock)).index(concept)
            for unit, items in (body.get("units") or {}).items():
                if unit not in ("USD", "USD/shares", "shares"):
                    continue
                for item in items:
                    value, end, start = _num(item.get("val")), item.get("end"), item.get("start")
                    form, filed = item.get("form", ""), item.get("filed", "")
                    if value is None or not end:
                        continue
                    if form.endswith("/A"):
                        amended.add((form, filed))
                    if flow and start:
                        span = _days(start, end)
                        target = annual if 350 <= span <= 380 else quarterly if 80 <= span <= 100 else None
                        if target is None:
                            continue
                        if target is annual and form in ANNUAL_FORMS:
                            year_ends.add(end)
                        cur = target[flow].get(end)
                        if cur is None or rank < cur[0] or (rank == cur[0] and filed > cur[1]):
                            target[flow][end] = (rank, filed, value)
                    elif stock and not start:
                        cur = instant[stock].get(end)
                        if cur is None or rank < cur[0] or (rank == cur[0] and filed > cur[1]):
                            instant[stock][end] = (rank, filed, value)
    years = sorted(year_ends)[-10:]
    table = []
    for end in years:
        row = {"fiscal_year_end": end}
        for label in FLOWS:
            hit = annual[label].get(end)
            row[label] = hit[2] if hit else None
        for label in STOCKS:
            hit = instant[label].get(end)
            row[label] = hit[2] if hit else None
        if row["total_liabilities"] is None and row["total_assets"] is not None and row["equity"] is not None:
            row["total_liabilities"] = row["total_assets"] - row["equity"]
            row["total_liabilities_is_assets_minus_equity"] = True
        table.append(row)

    q: dict = {}
    for label in QUARTERLY:
        for end, (_, _, value) in quarterly[label].items():
            q.setdefault(end, {})[label] = value
    for i, fye in enumerate(years):
        prev = years[i - 1] if i else None
        inside = sorted(e for e in q if e < fye and (prev is None or e > prev) and _days(e, fye) < 300)
        if len(inside) == 3 and fye not in q:
            derived_q = {"derived_as_year_minus_three_quarters": True}
            for label in ("revenue", "gross_profit", "operating_income", "net_income", "eps_diluted"):
                parts = [q[e].get(label) for e in inside]
                year_value = annual[label].get(fye)
                if year_value and all(p is not None for p in parts):
                    derived_q[label] = round(year_value[2] - sum(parts), 4)
            q[fye] = derived_q
    ends = sorted(q)
    quarters = []
    for end in ends[-9:]:
        row = {"quarter_end": end, **{label: q[end].get(label) for label in QUARTERLY}}
        if q[end].get("derived_as_year_minus_three_quarters"):
            row["derived_as_year_minus_three_quarters"] = True
        year_ago = [e for e in ends if 350 <= _days(e, end) <= 380]
        for label in ("revenue", "operating_income", "net_income"):
            before = q[year_ago[0]].get(label) if year_ago else None
            row[label + "_growth_vs_year_ago"] = _ratio(row[label] - before, abs(before)) if row[label] is not None and before else None
        quarters.append(row)
    last4 = ends[-4:]
    # Gaps up to 120 days allow 52-53-week retailers whose fourth quarter is 16 weeks (Costco);
    # the four quarter ends must still span about a year.
    consecutive = (len(last4) == 4 and all(80 <= _days(a, b) <= 120 for a, b in zip(last4, last4[1:]))
                   and 250 <= _days(last4[0], last4[-1]) <= 300)
    ttm = None
    if consecutive:
        ttm = {"four_quarters_ending": last4[-1]}
        for label in ("revenue", "operating_income", "net_income", "eps_diluted"):
            parts = [q[e].get(label) for e in last4]
            ttm[label] = round(sum(parts), 4) if all(p is not None for p in parts) else None
    latest_balance = {}
    for label in STOCKS:
        if instant[label]:
            end = max(instant[label])
            latest_balance[label] = {"as_of": end, "value": instant[label][end][2]}
    recent_amended = sorted({(f, d) for f, d in amended if d >= "2025-01-01"})
    return {"annual": table, "quarters": quarters, "trailing_twelve_months": ttm, "latest_balance": latest_balance,
            "amended_filings_since_2025": [{"form": f, "filed_at": d} for f, d in recent_amended]}


def derived(annual: list[dict]) -> list[dict]:
    """Per-year ratios computed by code from the annual table (margins, growth, free cash flow, debt,
    dilution, payouts); None wherever an input is missing or a denominator is zero."""
    out, prev = [], None
    for row in annual:
        rev, ni, ocf, capex = row["revenue"], row["net_income"], row["operating_cash_flow"], row["capital_expenditure"]
        sbc = row["stock_based_compensation"]
        fcf = None if ocf is None or capex is None else ocf - capex
        debt = None if row["long_term_debt"] is None and row["current_debt"] is None else (row["long_term_debt"] or 0) + (row["current_debt"] or 0)
        out.append({
            "fiscal_year_end": row["fiscal_year_end"],
            "revenue_growth": _ratio(rev - prev["revenue"], prev["revenue"]) if prev and rev is not None and prev["revenue"] else None,
            "gross_margin": _ratio(row["gross_profit"], rev),
            "operating_margin": _ratio(row["operating_income"], rev),
            "net_margin": _ratio(ni, rev),
            "research_and_development_over_revenue": _ratio(row["research_and_development"], rev),
            "stock_based_compensation_over_revenue": _ratio(sbc, rev),
            "cash_conversion_ocf_over_net_income": _ratio(ocf, ni) if ni and ni > 0 else None,
            "free_cash_flow": fcf,
            "free_cash_flow_after_stock_based_compensation": None if fcf is None or sbc is None else fcf - sbc,
            "capex_over_revenue": _ratio(capex, rev),
            "capex_over_depreciation": _ratio(capex, row["depreciation_and_amortization"]),
            "return_on_equity": _ratio(ni, row["equity"]) if row["equity"] and row["equity"] > 0 else None,
            "liabilities_over_assets": _ratio(row["total_liabilities"], row["total_assets"]),
            "total_debt": debt,
            "receivables_over_revenue": _ratio(row["receivables"], rev),
            "inventory_over_revenue": _ratio(row["inventory"], rev),
            "diluted_share_count_change": _ratio(row["diluted_shares"] - prev["diluted_shares"], prev["diluted_shares"])
            if prev and row["diluted_shares"] and prev["diluted_shares"] else None,
            "buybacks_plus_dividends": (row["buybacks"] or 0) + (row["dividends_paid"] or 0)
            if row["buybacks"] is not None or row["dividends_paid"] is not None else None,
        })
        prev = row
    return out


def valuation(price, fin: dict, ratios: list[dict]):
    """Multiples and per-share inputs at `price` (analyst-lab/evidence.py: valuation). The lab's two
    older blocks (a fixed 9% market return) are left out, as in the backend's other evidence."""
    annual = fin["annual"]
    if price is None or not annual:
        return None, None
    last, r = annual[-1], ratios[-1]
    quarter_shares = [x["diluted_shares"] for x in fin["quarters"] if x.get("diluted_shares")]
    shares = quarter_shares[-1] if quarter_shares else last["diluted_shares"]
    if not shares:
        shares = fin["latest_balance"].get("shares_outstanding", {}).get("value")
    if not shares:
        return {"share_price_usd": price, "note": "No share count in the record, so no market value or multiples."}, None
    cap = price * shares
    bal = fin["latest_balance"]

    def latest(label):
        return bal.get(label, {}).get("value")

    debt = None if latest("long_term_debt") is None and latest("current_debt") is None else (latest("long_term_debt") or 0) + (latest("current_debt") or 0)
    liquid = (latest("cash") or 0) + (latest("short_term_investments") or 0)
    ev = None if debt is None else cap + debt - liquid
    ttm = fin["trailing_twelve_months"] or {}
    fcf, fcf_sbc, ni = r["free_cash_flow"], r["free_cash_flow_after_stock_based_compensation"], last["net_income"]
    out = {
        "share_price_usd": price,
        "diluted_shares_used": shares,
        "market_value": round(cap),
        "total_debt_latest": debt,
        "debt_caveat": "Debt uses the standard long-term and current debt tags only. It can understate debt for lenders and for companies with a finance arm, which also makes enterprise value unreliable for them.",
        "cash_and_short_term_investments_latest": liquid,
        "enterprise_value": None if ev is None else round(ev),
        "price_to_earnings_latest_fiscal_year": _ratio(price, last["eps_diluted"]) if last["eps_diluted"] and last["eps_diluted"] > 0 else None,
        "price_to_earnings_trailing_twelve_months": _ratio(price, ttm.get("eps_diluted")) if ttm.get("eps_diluted") and ttm["eps_diluted"] > 0 else None,
        "market_value_to_revenue": _ratio(cap, ttm.get("revenue") or last["revenue"]),
        "market_value_to_book_equity": _ratio(cap, latest("equity")) if latest("equity") and latest("equity") > 0 else None,
        "enterprise_value_to_operating_income": _ratio(ev, last["operating_income"]) if ev and last["operating_income"] and last["operating_income"] > 0 else None,
        "free_cash_flow_yield": _ratio(fcf, cap),
        "free_cash_flow_after_stock_pay_yield": _ratio(fcf_sbc, cap),
        "earnings_yield": _ratio(ni, cap),
        "buyback_and_dividend_yield": _ratio(r["buybacks_plus_dividends"], cap),
    }
    span = len(annual) - 1
    five = min(5, span)
    out["growth_actually_delivered"] = {
        f"revenue_annual_growth_last_{five}_years": _cagr(annual[-1 - five]["revenue"], last["revenue"], five) if five else None,
        f"net_income_annual_growth_last_{five}_years": _cagr(annual[-1 - five]["net_income"], ni, five) if five else None,
        f"free_cash_flow_annual_growth_last_{five}_years": _cagr(ratios[-1 - five]["free_cash_flow"], fcf, five) if five else None,
        f"revenue_annual_growth_last_{span}_years": _cagr(annual[0]["revenue"], last["revenue"], span) if span else None,
    }
    eps_total = (ttm.get("eps_diluted") or last["eps_diluted"] or 0) * shares
    per_share = {
        "earnings_per_share": round(eps_total / shares, 4),
        "revenue_per_share": round((ttm.get("revenue") or last["revenue"]) / shares, 4) if (ttm.get("revenue") or last["revenue"]) else None,
        "dividend_yield": _ratio(last["dividends_paid"], cap) or 0.0,
    }
    return out, per_share


# ---- the multiple model (analyst-lab/key.py: required_return, risk_premium, multiple_model) ----

def required_return() -> float:
    """The market required return: bisect (60 steps over 3%-12%) for the rate at which the warranted
    multiple of MARKET's growth, return on new investment and advantage years equals MARKET's multiple."""
    low, high = 0.03, 0.12
    for _ in range(60):
        mid = (low + high) / 2
        if model.warranted_pe(MARKET["growth"], MARKET["return_on_new_investment"], MARKET["advantage_years"], mid) > MARKET["multiple"]:
            low = mid
        else:
            high = mid
    return round(mid, 4)


def risk_premium(annual: list[dict], ratios: list[dict], industry_code) -> dict:
    """A company's risk adjustment to the required return, from points for losses, margin swings,
    revenue drops and debt (SIC codes starting with 6 are treated as lenders), capped at 4 then less
    half a point. Returns the premium as a fraction with its reasons."""
    lender = str(industry_code or "").startswith("6")
    points, reasons = 0.0, []
    losses = sum(1 for a in annual if a["net_income"] is not None and a["net_income"] < 0)
    if annual and annual[-1]["net_income"] is not None and annual[-1]["net_income"] < 0:
        points += 1.0; reasons.append("a net loss in the latest fiscal year (+1.0)")
    if losses >= 3:
        points += 1.0; reasons.append(f"{losses} loss years in the last {len(annual)} (+1.0)")
    elif losses >= 1:
        points += 0.5; reasons.append(f"{losses} loss year(s) in the last {len(annual)} (+0.5)")
    margins = [r["operating_margin"] for r in ratios if r["operating_margin"] is not None]
    if len(margins) >= 5:
        mean = sum(margins) / len(margins)
        spread = (sum((m - mean) ** 2 for m in margins) / len(margins)) ** 0.5
        if spread > 0.08:
            points += 1.0; reasons.append(f"operating margin has swung widely, {spread * 100:.0f} points standard deviation (+1.0)")
        elif spread > 0.03:
            points += 0.5; reasons.append(f"operating margin has moved {spread * 100:.0f} points standard deviation (+0.5)")
    if any(r["revenue_growth"] is not None and r["revenue_growth"] < -0.10 for r in ratios):
        points += 0.5; reasons.append("revenue fell more than 10% in at least one year (+0.5)")
    if lender:
        points += 0.5; reasons.append("a lender or financial company, where borrowing is the business (+0.5)")
    elif ratios and annual:
        debt, operating = ratios[-1]["total_debt"], annual[-1]["operating_income"]
        if debt and (operating is None or operating <= 0):
            points += 1.0; reasons.append("debt with no operating profit to service it (+1.0)")
        elif debt and operating and debt / operating > 4:
            points += 0.5; reasons.append(f"debt is {debt / operating:.1f} times operating income (+0.5)")
    premium = min(points, 4.0) - 0.5
    return {"premium": round(premium / 100, 4), "reasons": reasons or ["a steady record: no losses, stable margins, modest debt"],
            "how_it_works": "Points are added for losses, unstable margins, falling revenue and heavy debt, capped at 4, then half a point is taken off so an ordinary large company gets no premium. The scale is a convention."}


def _shared_blocks() -> dict:
    """Blocks the lab built from its whole test set; identical in every frozen file."""
    for path in sorted(FROZEN_EVIDENCE.glob("*.json")):
        try:
            ev = json.loads(path.read_text())
            mm = ev.get("multiple_model") or {}
            if mm.get("base_rates_from_kea_history") is not None:
                return {"base_rates": mm.get("base_rates_from_kea_history"), "sample": mm.get("how_multiples_moved_in_this_test_set"),
                        "us_market": (ev.get("reference_multiples") or {}).get("us_market")}
        except (OSError, ValueError):
            continue
    return {"base_rates": None, "sample": None, "us_market": None}


def multiple_model(price: float, per_share: dict, annual, ratios, growth_delivered, industry_code, shared: dict) -> dict:
    """The evidence file's multiple_model block: required return (market plus risk premium), today's
    multiple, the years-of-advantage table over GROWTHS x RETURNS (when earnings are positive), the
    company's record and the lab's shared base rates."""
    market_k = required_return()
    risk = risk_premium(annual, ratios, industry_code)
    k = round(market_k + risk["premium"], 4)
    eps, revenue = per_share["earnings_per_share"], per_share["revenue_per_share"]
    pe = round(price / eps, 2) if eps and eps > 0 else None
    table = None
    if pe:
        table = {f"earnings_growth_{int(g * 100)}pct": {f"return_on_new_investment_{int(r * 100)}pct": model.implied_years(pe, g, r, k) for r in RETURNS}
                 for g in GROWTHS}
    record = {
        "return_on_equity_by_year": {r["fiscal_year_end"]: r["return_on_equity"] for r in ratios[-6:]},
        "net_margin_by_year": {r["fiscal_year_end"]: r["net_margin"] for r in ratios[-6:]},
        "growth_delivered": growth_delivered,
        "years_of_positive_net_income_in_last_ten": sum(1 for a in annual if a["net_income"] and a["net_income"] > 0),
        "note": "Return on equity is the nearest figure in the file to return on new investment. It overstates it where buybacks have shrunk equity and is not meaningful where equity is negative.",
    }
    return {
        "what_this_is": "A multiple stands for growth, the return on reinvested money, and how many years the advantage lasts; after that the company is worth the steady-state multiple of its earnings. Code applies this to turn your cases into a value.",
        "required_return": k,
        "market_required_return": market_k,
        "risk_adjustment": risk,
        "dividend_yield": per_share["dividend_yield"],
        "how_the_market_required_return_was_set": f"It is the return at which the U.S. market's own multiple ({MARKET['multiple']} times trailing earnings) is justified by {int(MARKET['growth'] * 100)}% growth and an {int(MARKET['return_on_new_investment'] * 100)}% return on new investment sustained for {MARKET['advantage_years']} years. So an average company at the market's multiple is priced for {MARKET['advantage_years']} years of advantage and comes out as a Hold. These three market inputs are conventions, not measurements. This company's own required return adds the risk adjustment below.",
        "steady_state_multiple": round(1 / k, 1),
        "share_price_usd": price,
        "reported_earnings_per_share": eps if eps and eps > 0 else None,
        "revenue_per_share": revenue,
        "multiple_of_reported_earnings_today": pe,
        "years_of_advantage_the_price_pays_for": table or "not calculable on reported earnings, which are zero or negative; use a normal margin",
        "us_market_for_comparison": {"multiple": MARKET["multiple"], "years_of_advantage_paid_for": MARKET["advantage_years"],
                                     "at_growth": MARKET["growth"], "at_return_on_new_investment": MARKET["return_on_new_investment"]},
        "this_company_record": record,
        "base_rates_from_kea_history": shared["base_rates"],
        "how_multiples_moved_in_this_test_set": shared["sample"],
    }


# ---- assembling, qualifying, validating ----------------------------------------------------

def qualifies(fin: dict) -> bool:
    """At least three annual years with revenue and net income, and a trailing-twelve-months block."""
    years = [a for a in fin["annual"] if a.get("revenue") is not None and a.get("net_income") is not None]
    return len(years) >= 3 and fin.get("trailing_twelve_months") is not None


def build(cik: str, ticker: str, facts: dict, submissions: dict, close, *, today: str | None = None) -> dict:
    """The evidence file. `close` is {"price", "date", "source"} or None. Raises EvidenceUnavailable."""
    fin = financials(facts)
    if not qualifies(fin) or not close or not close.get("price") or close["price"] <= 0:
        raise EvidenceUnavailable(REFUSAL)
    price = float(close["price"])
    ratios = derived(fin["annual"])
    val, per_share = valuation(price, fin, ratios)
    if not per_share:
        raise EvidenceUnavailable(REFUSAL)
    industry_code = str(submissions.get("sic") or "") or None
    name = submissions.get("name") or ticker
    shared = _shared_blocks()
    evidence = {
        "frozen_on": today or date.today().isoformat(),
        "company": {"cik": cik, "name": name, "industry_code": industry_code, "industry": submissions.get("sicDescription"),
                    "short_name": _short(name), "ticker": ticker},
        "units": "USD unless a field name says otherwise; ratios, growth rates and yields are fractions (0.25 = 25%)",
        "share_price": {"usd": price, "close_date": close.get("date"), "source": close.get("source")},
        "valuation_calculated_by_code": val,
        "annual_figures": fin["annual"],
        "annual_ratios_calculated_by_code": ratios,
        "quarters": fin["quarters"],
        "trailing_twelve_months": fin["trailing_twelve_months"],
        "latest_balance_sheet_items": fin["latest_balance"],
        "amended_filings_since_2025": fin["amended_filings_since_2025"],
        "insider_trades": {"note": "Assembled during the analysis from the last 180 days of Form 4 filings."},
        "not_available": ["analyst estimates", "earnings call transcripts", "news", "fund holdings (13F)", "short interest",
                          "filing text and footnotes", "segment figures", "the stock's price history", "peer multiples"],
        "own_multiple_history": None,
        "multiple_model": multiple_model(price, per_share, fin["annual"], ratios, val.get("growth_actually_delivered"), industry_code, shared),
        "reference_multiples": {"us_market": shared["us_market"],
                                "note": "Built on demand from the SEC's public filings; this company is outside the thirty-company test set, so no peer ranking is given."},
        "built_on_demand": {"source": "SEC companyfacts and submissions APIs", "price_source": close.get("source")},
    }
    return evidence


def _short(name: str) -> str:
    words = [w for w in name.replace(",", " ").split() if w.upper() not in ("INC", "INC.", "CORP", "CORP.", "CORPORATION", "CO", "CO.", "LTD", "PLC", "HOLDINGS")]
    while words and words[-1] in ("&", "AND", "and"):
        words.pop()
    titled = " ".join(w if any(c.islower() for c in w) else w.capitalize() for w in words)
    return titled or name


def validate(evidence: dict) -> list[str]:
    """Everything the pipeline reads from an evidence file, checked. Returns the problems (empty
    when the file is usable). The frozen files pass this too."""
    problems = []
    company = evidence.get("company") or {}
    for key in ("cik", "short_name", "ticker"):
        if not company.get(key):
            problems.append(f"company.{key} missing")
    sp = evidence.get("share_price") or {}
    if not isinstance(sp.get("usd"), (int, float)) or sp["usd"] <= 0:
        problems.append("share_price.usd missing")
    val = evidence.get("valuation_calculated_by_code")
    if not isinstance(val, dict) or not isinstance(val.get("market_value"), (int, float)):
        problems.append("valuation_calculated_by_code.market_value missing")
    annual = evidence.get("annual_figures") or []
    if len([a for a in annual if a.get("revenue") is not None and a.get("net_income") is not None]) < 3:
        problems.append("fewer than three years of revenue and net income")
    if len(evidence.get("annual_ratios_calculated_by_code") or []) != len(annual):
        problems.append("annual ratios don't match the annual figures")
    if not isinstance(evidence.get("quarters"), list) or not evidence["quarters"]:
        problems.append("quarters missing")
    ttm = evidence.get("trailing_twelve_months")
    if not isinstance(ttm, dict) or not ttm.get("four_quarters_ending"):
        problems.append("trailing_twelve_months.four_quarters_ending missing")
    mm = evidence.get("multiple_model")
    if not isinstance(mm, dict):
        problems.append("multiple_model missing")
    else:
        for key in ("required_return", "share_price_usd", "years_of_advantage_the_price_pays_for", "steady_state_multiple"):
            if mm.get(key) is None:
                problems.append(f"multiple_model.{key} missing")
        if "reported_earnings_per_share" not in mm or "multiple_of_reported_earnings_today" not in mm or "revenue_per_share" not in mm:
            problems.append("multiple_model earnings fields missing")
    return problems


def choose_evidence(frozen: dict, *, ticker: str, cik: str, builder, reprice):
    """Frozen evidence when it is complete and current; otherwise a fresh build.

    A frozen file is rebuilt when it lacks anything the pipeline needs (Costco's has no trailing
    twelve months) or when the company has filed a 10-Q or 10-K since the file was frozen. If the
    rebuild fails, a complete frozen file is still used; an incomplete one stops the run.
    Returns (evidence, origin) with origin "frozen" or "rebuilt"."""
    problems = validate(frozen)
    stale = False
    if not problems:
        try:
            stale = builder.filed_since(cik, frozen.get("frozen_on"))
        except Exception:
            stale = False
    if not problems and not stale:
        return reprice(frozen), "frozen"
    try:
        return builder.load_or_build(ticker, cik), "rebuilt"
    except EvidenceUnavailable:
        if problems:
            raise
        return reprice(frozen), "frozen"


class OnDemandEvidence:
    """Builds and caches evidence for companies outside the frozen set. `fetch(url) -> bytes` is
    the pipeline's sec.gov fetcher; `prices` is the analyst's close source."""

    def __init__(self, cache_dir: Path, *, fetch, prices, today=None):
        self.cache_dir = Path(cache_dir)
        self._fetch = fetch
        self._prices = prices
        self._today = today

    def _path(self, cik: str) -> Path:
        return self.cache_dir / f"{cik}.json"

    def filed_since(self, cik: str, frozen_on) -> bool:
        """True when the SEC shows a 10-Q or 10-K filed after `frozen_on` (one submissions read)."""
        if not frozen_on:
            return True
        recent = (json.loads(self._fetch(SUBMISSIONS.format(cik=cik))).get("filings") or {}).get("recent") or {}
        latest = max((d for f, d in zip(recent.get("form") or [], recent.get("filingDate") or [])
                      if f in ("10-Q", "10-K", "10-Q/A", "10-K/A") and isinstance(d, str)), default=None)
        return bool(latest and latest > str(frozen_on))

    def load_or_build(self, ticker: str, cik: str) -> dict:
        """Cached evidence if younger than REBUILD_DAYS, for this ticker and valid; else build it from SEC
        company facts and submissions at the latest close and cache it. Raises EvidenceUnavailable (no
        close, SEC unreadable, ticker not the CIK's, or the result fails validation)."""
        today = self._today or date.today().isoformat()
        path = self._path(cik)
        try:
            cached = json.loads(path.read_text())
            fresh = (date.fromisoformat(today) - date.fromisoformat(cached["frozen_on"])).days < REBUILD_DAYS
            if fresh and (cached.get("company") or {}).get("ticker") == ticker and not validate(cached):
                return cached
        except (OSError, ValueError, KeyError, TypeError):
            pass
        close = self._prices.latest_close(ticker) if self._prices is not None else None
        if not close:
            raise EvidenceUnavailable(REFUSAL)
        try:
            facts = json.loads(self._fetch(COMPANYFACTS.format(cik=cik))).get("facts") or {}
            submissions = json.loads(self._fetch(SUBMISSIONS.format(cik=cik)))
        except EvidenceUnavailable:
            raise
        except Exception:
            raise EvidenceUnavailable("The SEC's records for this company couldn't be read just now. Nothing was spent; try again later.") from None
        tickers = [t.upper() for t in submissions.get("tickers") or []]
        if tickers and ticker.upper() not in tickers:
            raise EvidenceUnavailable(f"The SEC lists {cik} under {', '.join(tickers[:3])}, not {ticker}.")
        evidence = build(cik, ticker, facts, submissions, close, today=today)
        problems = validate(evidence)
        if problems:
            raise EvidenceUnavailable(REFUSAL)
        self._save(path, evidence)
        return evidence

    def _save(self, path: Path, evidence: dict) -> None:
        try:
            path.parent.mkdir(parents=True, exist_ok=True)
            handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=path.name, suffix=".tmp")
            with os.fdopen(handle, "w") as stream:
                json.dump(evidence, stream, indent=1)
            os.replace(temporary, path)
        except OSError:
            pass
