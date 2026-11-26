"""Build one frozen evidence file per company from Kea's private SEC cache.

Read-only against the cache. Nothing here calls a model or the network.
Every figure the analysts see comes from this file, so the checker in
check.py can verify what they write against it. All arithmetic is done here.
"""
from __future__ import annotations

import gzip
import json
import os
import sqlite3
from collections import defaultdict
from datetime import date
from pathlib import Path

CACHE = Path(os.environ.get(
    "KEA_SEC_CACHE",
    "/Users/dylanszeto/Projects/kea-development/.cache/operator-pilot/sec-cache20"))
LAB = Path(__file__).resolve().parent
EVIDENCE_DIR = LAB / "evidence"

# Label -> concepts tried in order. The first concept with a value for a period wins.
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


def _ro(name: str) -> sqlite3.Connection:
    return sqlite3.connect(f"file:{CACHE / name}?mode=ro", uri=True)


def _days(start: str, end: str) -> int:
    return (date.fromisoformat(end) - date.fromisoformat(start)).days


def _num(text) -> float | None:
    try:
        return float(text)
    except (TypeError, ValueError):
        return None


def _snapshot(con: sqlite3.Connection, cik: str) -> dict:
    row = con.execute("select compressed_json from sec_company_snapshot where cik = ? "
                      "order by retrieved_at desc limit 1", (cik,)).fetchone()
    return json.loads(gzip.decompress(row[0])) if row else {}


def issuers() -> list[dict]:
    """Every issuer in the cache with its name and SEC industry."""
    con = _ro("market-history.sqlite3")
    industry = {c: (code, name) for c, code, name in con.execute("select cik, code, name from sec_current_industry")}
    out = []
    for (cik,) in con.execute("select distinct cik from sec_company_snapshot"):
        code, ind = industry.get(cik, (None, None))
        out.append({"cik": cik, "name": _snapshot(con, cik).get("entityName"), "industry_code": code, "industry": ind})
    return out


def financials(cik: str) -> dict:
    """Annual, quarterly and balance-sheet series from the stored SEC record.

    Where a period was reported more than once, the latest filing wins, so the
    last three years are on today's share basis.
    """
    con = _ro("market-history.sqlite3")
    facts = _snapshot(con, cik).get("facts", {})
    annual: dict = defaultdict(dict)     # label -> {period_end: (rank, filed, value)}
    quarterly: dict = defaultdict(dict)
    instant: dict = defaultdict(dict)
    amended, year_ends = set(), set()
    for taxonomy in ("us-gaap", "ifrs-full", "dei"):
        for concept, body in facts.get(taxonomy, {}).items():
            flow = next((label for label, cs in FLOWS.items() if concept in cs), None)
            stock = next((label for label, cs in STOCKS.items() if concept in cs), None)
            if not flow and not stock:
                continue
            rank = (FLOWS.get(flow) or STOCKS.get(stock)).index(concept)
            for unit, items in body.get("units", {}).items():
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

    # Quarters. A fourth quarter is not reported on its own, so it is the year minus the other three.
    q: dict = {}
    for label in QUARTERLY:
        for end, (_, _, value) in quarterly[label].items():
            q.setdefault(end, {})[label] = value
    for i, fye in enumerate(years):
        prev = years[i - 1] if i else None
        inside = sorted(e for e in q if e < fye and (prev is None or e > prev) and _days(e, fye) < 300)
        if len(inside) == 3 and fye not in q:
            derived = {"derived_as_year_minus_three_quarters": True}
            for label in ("revenue", "gross_profit", "operating_income", "net_income", "eps_diluted"):
                parts = [q[e].get(label) for e in inside]
                year_value = annual[label].get(fye)
                if year_value and all(p is not None for p in parts):
                    derived[label] = round(year_value[2] - sum(parts), 4)
            q[fye] = derived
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
    consecutive = len(last4) == 4 and all(80 <= _days(a, b) <= 100 for a, b in zip(last4, last4[1:]))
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


def _ratio(a, b):
    return None if a is None or b in (None, 0) else round(a / b, 4)


def _cagr(first, last, years):
    if first is None or last is None or first <= 0 or last <= 0 or years <= 0:
        return None
    return round((last / first) ** (1 / years) - 1, 4)


def derived(annual: list[dict]) -> list[dict]:
    """Ratios calculated by code so no model has to do arithmetic."""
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


def _required_growth(value: float, base: float, exit_multiple: float, rate: float = 0.09, years: int = 10) -> float | None:
    """Annual growth in the base figure for `years` years that makes its present value at `rate`
    equal `value`, if the company is then worth `exit_multiple` times that figure. Bisection."""
    if base <= 0 or value <= 0:
        return None

    def present(g: float) -> float:
        total, cash = 0.0, base
        for year in range(1, years + 1):
            cash *= 1 + g
            total += cash / (1 + rate) ** year
        return total + cash * exit_multiple / (1 + rate) ** years

    low, high = -0.5, 1.5
    if present(low) > value or present(high) < value:
        return None
    for _ in range(80):
        mid = (low + high) / 2
        low, high = (mid, high) if present(mid) < value else (low, mid)
    return round((low + high) / 2, 4)


def valuation(price: float | None, fin: dict, ratios: list[dict]) -> dict | None:
    """Multiples and what the price requires. Calculated by code from the price and the figures."""
    annual = fin["annual"]
    if price is None or not annual:
        return None
    last, r = annual[-1], ratios[-1]
    quarter_shares = [x["diluted_shares"] for x in fin["quarters"] if x.get("diluted_shares")]
    shares = quarter_shares[-1] if quarter_shares else last["diluted_shares"]
    if not shares:   # no diluted count reported: fall back to shares outstanding
        shares = fin["latest_balance"].get("shares_outstanding", {}).get("value")
    if not shares:
        return {"share_price_usd": price, "note": "No share count in the record, so no market value or multiples."}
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
    need = {}
    for label, base in (("free_cash_flow", fcf), ("free_cash_flow_after_stock_pay", fcf_sbc), ("net_income", ni)):
        if base is not None and base > 0:
            need[label] = {f"if_worth_{m}_times_it_in_ten_years": _required_growth(cap, base, m) for m in (15, 20, 25, 30)}
        else:
            need[label] = "not calculable: the base figure is zero, negative or missing"
    out["growth_the_price_requires"] = {
        "meaning": "Annual growth in the named figure for ten years that justifies today's market value at a 9% required return, for four different assumptions about what multiple of that figure the company is worth in year ten. The answer depends heavily on that ending multiple, which is a judgment. This lens does not fit lenders or companies with no profit.",
        **need}
    per_share = {}
    for label, total in (("earnings_per_share", (ttm.get("eps_diluted") or last["eps_diluted"] or 0) * shares),
                         ("free_cash_flow_per_share", fcf), ("free_cash_flow_after_stock_pay_per_share", fcf_sbc),
                         ("revenue_per_share", ttm.get("revenue") or last["revenue"]), ("book_value_per_share", latest("equity"))):
        value = None if total is None else round(total / shares, 4)
        per_share[label] = {"value": value, "current_multiple": _ratio(price, value) if value and value > 0 else None}
    dividend_yield = _ratio(last["dividends_paid"], cap) or 0.0
    priced_in = {f"if_the_multiple_ends_at_{pct}pct_of_today": round(((1.09 - dividend_yield) ** 3 / (pct / 100)) ** (1 / 3) - 1, 4)
                 for pct in (130, 120, 110, 100, 90, 80, 70, 60)}
    out["scenario_inputs"] = {
        "share_price_usd": price,
        "per_share": per_share,
        "priced_in": {
            "meaning": "The annual per-share growth over three years at which this stock returns the same as the market from today's price, for different outcomes on the multiple. It is the same for every basis. This is what the market is already paying for.",
            "per_share_growth_for_a_market_return": priced_in},
        "dividend_yield": _ratio(last["dividends_paid"], cap) or 0.0,
        "market_return_assumption": 0.09,
        "market_return_note": "9% a year is a round long-run convention for U.S. stocks, used as the yardstick for every company. It is not a forecast.",
    }
    span = len(annual) - 1
    five = min(5, span)
    out["growth_actually_delivered"] = {
        f"revenue_annual_growth_last_{five}_years": _cagr(annual[-1 - five]["revenue"], last["revenue"], five) if five else None,
        f"net_income_annual_growth_last_{five}_years": _cagr(annual[-1 - five]["net_income"], ni, five) if five else None,
        f"free_cash_flow_annual_growth_last_{five}_years": _cagr(ratios[-1 - five]["free_cash_flow"], fcf, five) if five else None,
        f"revenue_annual_growth_last_{span}_years": _cagr(annual[0]["revenue"], last["revenue"], span) if span else None,
    }
    return out


def insiders(cik: str) -> dict:
    """Twelve months of reported insider trades, open-market buys and sells separated."""
    con = _ro("insider-history.sqlite3")
    buys, sells, other = [], [], defaultdict(int)
    for key in (cik.lstrip("0"), cik):
        for (payload,) in con.execute("select payload from insider_trades where cik = ? order by filed_at desc", (key,)):
            _collect(payload, buys, sells, other)
        if buys or sells or other:
            break

    def total(items):
        return round(sum(i["value_usd"] or 0 for i in items))

    def top(items):
        return sorted(items, key=lambda i: -(i["value_usd"] or 0))[:8]

    return {
        "window": "filings from 2025-10-01 to 2026-09-30",
        "open_market_purchases": {"count": len(buys), "total_usd": total(buys),
                                  "under_scheduled_plan": sum(i["scheduled_plan"] for i in buys), "largest": top(buys)},
        "open_market_sales": {"count": len(sells), "total_usd": total(sells),
                              "under_scheduled_plan": sum(i["scheduled_plan"] for i in sells), "largest": top(sells)},
        "other_transaction_codes": dict(other),
    }


def _collect(payload, buys, sells, other):
    p = json.loads(payload)
    code = p.get("code")
    shares, price = _num(p.get("shares")), _num(p.get("price_per_share"))
    item = {
        "date": p.get("transaction_date"),
        "who": "; ".join(o.get("name", "") for o in p.get("reporting_owners", [])),
        "roles": sorted({r for o in p.get("reporting_owners", []) for r in o.get("roles", [])}),
        "title": next((o.get("title") for o in p.get("reporting_owners", []) if o.get("title")), None),
        "shares": shares, "price": price,
        "value_usd": round(shares * price) if shares is not None and price is not None else None,
        "scheduled_plan": bool(p.get("filing", {}).get("scheduled_plan")),
    }
    if code == "P":
        buys.append(item)
    elif code == "S":
        sells.append(item)
    else:
        other[code or "unknown"] += 1


def build(cik: str, meta: dict, price: float | None = None, price_date: str | None = None) -> dict:
    fin = financials(cik)
    ratios = derived(fin["annual"])
    return {
        "frozen_on": date.today().isoformat(),
        "company": meta,
        "units": "USD unless a field name says otherwise; ratios, growth rates and yields are fractions (0.25 = 25%)",
        "share_price": {"usd": price, "close_date": price_date} if price is not None else None,
        "valuation_calculated_by_code": valuation(price, fin, ratios),
        "annual_figures": fin["annual"],
        "annual_ratios_calculated_by_code": ratios,
        "quarters": fin["quarters"],
        "trailing_twelve_months": fin["trailing_twelve_months"],
        "latest_balance_sheet_items": fin["latest_balance"],
        "amended_filings_since_2025": fin["amended_filings_since_2025"],
        "insider_trades": insiders(cik),
        "not_available": ["analyst estimates", "earnings call transcripts", "news", "fund holdings (13F)", "short interest",
                          "filing text and footnotes", "segment figures", "the stock's price history and its own past multiples",
                          "peer multiples"] + ([] if price is not None else ["share price"]),
    }


def write(cik: str, meta: dict, price: float | None = None, price_date: str | None = None) -> Path:
    EVIDENCE_DIR.mkdir(exist_ok=True)
    path = EVIDENCE_DIR / f"{cik}.json"
    path.write_text(json.dumps(build(cik, meta, price, price_date), indent=1))
    return path
