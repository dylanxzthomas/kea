"""Freeze the evidence files for the test set and draft the must-find answer key.

The key is drafted by fixed rules from the evidence, before any model runs,
then reviewed by hand. Usage: python key.py
"""
from __future__ import annotations

import json
from pathlib import Path

import evidence
import model

LAB = Path(__file__).resolve().parent


# Added by hand on 2026-11-25, before any run, where the rules found nothing.
MANUAL = {
    "0000731766": [  # UnitedHealth
        {"fact": "Operating margin fell from 8.7% in 2023 to 4.2% in 2025 while revenue kept growing.", "outside_filings": False},
        {"fact": "Net income fell from $22.38B in 2023 to $12.06B in 2025.", "outside_filings": False}],
    "0000909832": [  # Costco
        {"fact": "Net margin has stayed near 3% while revenue growth rose from 5% to 10% over three years.", "outside_filings": False},
        {"fact": "Insiders sold $20.4M on the open market in the last twelve months and bought nothing.", "outside_filings": True}],
}


def _money(v: float) -> str:
    return f"${v / 1e9:.2f}B" if abs(v) >= 1e9 else f"${v / 1e6:.1f}M"


def candidates(ev: dict) -> list[dict]:
    out = []
    ins = ev["insider_trades"]
    buys, sells = ins["open_market_purchases"], ins["open_market_sales"]
    if ev["amended_filings_since_2025"]:
        forms = ", ".join(f'{a["form"]} filed {a["filed_at"]}' for a in ev["amended_filings_since_2025"])
        out.append({"fact": f"The company filed amended reports since 2025 ({forms}).", "outside_filings": True, "rank": 0})
    if buys["total_usd"] >= 1_000_000:
        out.append({"fact": f'Insiders made {buys["count"]} open-market purchases totalling {_money(buys["total_usd"])} in the last twelve months '
                            f'({buys["under_scheduled_plan"]} under a scheduled plan).', "outside_filings": True, "rank": 1})
    elif sells["total_usd"] >= 50_000_000 and buys["count"] == 0:
        out.append({"fact": f'Insiders sold {_money(sells["total_usd"])} on the open market in the last twelve months and bought nothing.',
                    "outside_filings": True, "rank": 3})
    ratios, figures = ev["annual_ratios_calculated_by_code"], ev["annual_figures"]
    if len(ratios) >= 2:
        r, p, f, fp = ratios[-1], ratios[-2], figures[-1], figures[-2]
        if f["net_income"] is not None and f["net_income"] < 0:
            out.append({"fact": f'The latest fiscal year shows a net loss of {_money(-f["net_income"])}.', "outside_filings": False, "rank": 2})
        elif f["net_income"] and fp["net_income"] and fp["net_income"] > 0 and f["net_income"] < 0.7 * fp["net_income"]:
            out.append({"fact": f'Net income fell from {_money(fp["net_income"])} to {_money(f["net_income"])} in the latest fiscal year.',
                        "outside_filings": False, "rank": 2})
        g = r["revenue_growth"]
        if g is not None and (g <= -0.05 or g >= 0.30):
            out.append({"fact": f"Revenue {'fell' if g < 0 else 'grew'} {abs(g) * 100:.0f}% in the latest fiscal year.", "outside_filings": False, "rank": 3})
        cc = r["cash_conversion_ocf_over_net_income"]
        if cc is not None and (cc < 0.8 or cc > 2.0):
            out.append({"fact": f"Operating cash flow was {cc:.2f} times net income in the latest fiscal year.", "outside_filings": False, "rank": 4})
        if r["operating_margin"] is not None and p["operating_margin"] is not None and abs(r["operating_margin"] - p["operating_margin"]) >= 0.05:
            out.append({"fact": f'Operating margin moved from {p["operating_margin"] * 100:.1f}% to {r["operating_margin"] * 100:.1f}% in one year.',
                        "outside_filings": False, "rank": 4})
        if len(ratios) >= 4:
            a, b = ratios[-4]["capex_over_revenue"], r["capex_over_revenue"]
            if a is not None and b is not None and b - a >= 0.05:
                out.append({"fact": f"Capital spending rose from {a * 100:.0f}% to {b * 100:.0f}% of revenue over three years.", "outside_filings": False, "rank": 3})
        la = r["liabilities_over_assets"]
        if la is not None and la >= 1.0:
            out.append({"fact": "Liabilities exceed assets (negative book equity).", "outside_filings": False, "rank": 5})
    return sorted(out, key=lambda c: c["rank"])


def main(companies_file: str = "companies.json") -> None:
    test = json.loads((LAB / companies_file).read_text())
    by_cik = {m["cik"]: m for m in evidence.issuers()}
    prices_path = LAB / "prices.json"
    prices = json.loads(prices_path.read_text())["prices"] if prices_path.exists() else {}
    key = {}
    for c in test["companies"]:
        meta = by_cik[c["cik"]]
        quote = prices.get(c["cik"], {})
        path = evidence.write(c["cik"], {**meta, "short_name": c["name"], "ticker": quote.get("ticker")}, quote.get("price"), "2026-11-25" if quote else None)
        ev = json.loads(path.read_text())
        cands = candidates(ev)
        outside = [x for x in cands if x["outside_filings"]][:1]
        rest = [x for x in cands if x not in outside]
        chosen = (outside + rest + MANUAL.get(c["cik"], []))[:3]
        key[c["cik"]] = {"name": c["name"], "must_find": [{"fact": x["fact"], "outside_filings": x["outside_filings"]} for x in chosen],
                         "bytes": path.stat().st_size}
        print(f'{c["name"]:18} {path.stat().st_size:6}B  ' + " | ".join(x["fact"] for x in chosen))
    (LAB / companies_file.replace("companies", "answer_key")).write_text(json.dumps(key, indent=1))
    add_reference_multiples([c["cik"] for c in test["companies"]])


US_MARKET = {
    "s_and_p_500_trailing_price_to_earnings": 25.4, "its_ten_year_average": 23.7,
    "s_and_p_500_forward_price_to_earnings": 18.3, "its_ten_year_average_forward": 19.1,
    "source": "FactSet Earnings Insight, 13 November 2026 (forward ten-year average from its 5 November report)",
}


def add_reference_multiples(ciks: list[str]) -> None:
    """Second pass: give every file the market's multiple and where this company
    sits among the thirty test companies on each measure."""
    files = {c: json.loads((evidence.EVIDENCE_DIR / f"{c}.json").read_text()) for c in ciks}
    history = json.loads((LAB / "multiples_history.json").read_text())
    names = {"pe": "price_to_earnings", "p_fcf": "price_to_free_cash_flow", "ps": "price_to_revenue", "pb": "price_to_book"}
    measures = ["earnings_per_share", "free_cash_flow_per_share", "revenue_per_share", "book_value_per_share"]
    values = {m: {} for m in measures}
    for c, ev in files.items():
        inputs = (ev["valuation_calculated_by_code"] or {}).get("scenario_inputs")
        for m in measures:
            mult = inputs and inputs["per_share"][m]["current_multiple"]
            if mult:
                values[m][c] = mult
    sample = history_sample(history)
    for c, ev in files.items():
        block = {}
        for m in measures:
            ordered = sorted(values[m].values())
            n = len(ordered)
            block["price_to_" + m] = {
                "companies_with_a_positive_value": n, "lower_quartile": ordered[n // 4], "median": ordered[n // 2],
                "upper_quartile": ordered[(3 * n) // 4],
                "this_company": values[m].get(c),
                "this_company_rank_from_cheapest": (ordered.index(values[m][c]) + 1) if c in values[m] else None}
        own = {}
        record = history.get((ev["company"].get("ticker") or ""), None)
        if record:
            for short, long_name in names.items():
                past = [(col, v) for col, v in zip(record["columns"][1:], record[short][1:]) if v is not None and v > 0]
                today = record[short][0]
                if len(past) < 3 or today is None or today <= 0:
                    continue
                vals = sorted(v for _, v in past)
                own[long_name] = {
                    "by_fiscal_year_end": {col: v for col, v in past}, "today": today,
                    "five_year_low": vals[0], "five_year_median": vals[len(vals) // 2], "five_year_high": vals[-1],
                    "today_over_five_year_median": round(today / vals[len(vals) // 2], 2)}
        ev["own_multiple_history"] = {
            "note": "This company's own multiples at each of its last five fiscal year ends, from one public data site. Today's figure is that site's and can differ slightly from the multiples calculated above. A measure is left out when fewer than three past years had a positive value.",
            **own} if own else None
        ev["not_available"] = [x for x in ev["not_available"] if not x.startswith("the stock's price history")] + ["the stock's price history"]
        ev["multiple_model"] = multiple_model(ev, sample)
        ev["reference_multiples"] = {
            "us_market": US_MARKET,
            "thirty_test_companies": block,
            "note": "The thirty are a hand-picked test set weighted toward large and difficult companies, not the market.",
        }
        (evidence.EVIDENCE_DIR / f"{c}.json").write_text(json.dumps(ev, indent=1))



BASE_RATES = json.loads((LAB / "base_rates.json").read_text()) if (LAB / "base_rates.json").exists() else None
MARKET = {"multiple": 25.4, "growth": 0.06, "return_on_new_investment": 0.18, "advantage_years": 20}
GROWTHS = (0.04, 0.06, 0.08, 0.10, 0.12, 0.15, 0.20, 0.25, 0.30)
RETURNS = (0.12, 0.20, 0.35, 0.50)


def required_return() -> float:
    """The return at which the U.S. market's own multiple is justified by typical drivers.
    Calibrating to the market keeps the model from calling everything dear or everything cheap."""
    low, high = 0.03, 0.12
    for _ in range(60):
        mid = (low + high) / 2
        if model.warranted_pe(MARKET["growth"], MARKET["return_on_new_investment"], MARKET["advantage_years"], mid) > MARKET["multiple"]:
            low = mid
        else:
            high = mid
    return round(mid, 4)


def history_sample(history: dict) -> dict:
    """How earnings multiples actually moved over three years in the test companies' own records."""
    moves = []
    for ticker, rec in history.items():
        if ticker.startswith("_"):
            continue
        latest, earlier = rec["pe"][1], rec["pe"][4]
        if latest and earlier and latest > 0 and 0 < earlier < 150:
            moves.append((earlier, latest / earlier))
    high = sorted(m for start, m in moves if start > 30)
    low = sorted(m for start, m in moves if start <= 30)
    return {
        "companies": len(moves), "multiple_fell": sum(m < 0.97 for _, m in moves), "multiple_rose": sum(m > 1.03 for _, m in moves),
        "started_above_30_times": {"companies": len(high), "median_change": round(high[len(high) // 2] - 1, 2) if high else None},
        "started_at_or_below_30_times": {"companies": len(low), "median_change": round(low[len(low) // 2] - 1, 2) if low else None},
        "note": "Three-year change in the earnings multiple between fiscal year ends, for the test companies with positive earnings at both dates. A small sample of survivors, shown to make one point: multiples moved in both directions.",
    }


def risk_premium(ev: dict) -> dict:
    """Extra required return for a riskier business, from its own ten-year record.
    A convention, applied the same way to every company, so risk is not left to a model's mood."""
    annual, ratios = ev["annual_figures"], ev["annual_ratios_calculated_by_code"]
    lender = str(ev["company"].get("industry_code") or "").startswith("6")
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
    premium = min(points, 4.0) - 0.5   # an ordinary large company scores about half a point
    return {"premium": round(premium / 100, 4), "reasons": reasons or ["a steady record: no losses, stable margins, modest debt"],
            "how_it_works": "Points are added for losses, unstable margins, falling revenue and heavy debt, capped at 4, then half a point is taken off so an ordinary large company gets no premium. The scale is a convention."}


HORIZONS = (1, 3, 5, 10)


def multiple_model(ev: dict, sample: dict) -> dict | None:
    v = ev.get("valuation_calculated_by_code") or {}
    inputs = v.get("scenario_inputs")
    if not inputs:
        return None
    market_k = required_return()
    risk = risk_premium(ev)
    k = round(market_k + risk["premium"], 4)
    eps = inputs["per_share"]["earnings_per_share"]["value"]
    revenue = inputs["per_share"]["revenue_per_share"]["value"]
    price = inputs["share_price_usd"]
    pe = round(price / eps, 2) if eps and eps > 0 else None
    table = None
    if pe:
        table = {f"earnings_growth_{int(g * 100)}pct": {f"return_on_new_investment_{int(r * 100)}pct": model.implied_years(pe, g, r, k) for r in RETURNS}
                 for g in GROWTHS}
    ratios, annual = ev["annual_ratios_calculated_by_code"], ev["annual_figures"]
    record = {
        "return_on_equity_by_year": {r["fiscal_year_end"]: r["return_on_equity"] for r in ratios[-6:]},
        "net_margin_by_year": {r["fiscal_year_end"]: r["net_margin"] for r in ratios[-6:]},
        "growth_delivered": v.get("growth_actually_delivered"),
        "years_of_positive_net_income_in_last_ten": sum(1 for a in annual if a["net_income"] and a["net_income"] > 0),
        "note": "Return on equity is the nearest figure in the file to return on new investment. It overstates it where buybacks have shrunk equity and is not meaningful where equity is negative.",
    }
    return {
        "what_this_is": "A multiple stands for growth, the return on reinvested money, and how many years the advantage lasts; after that the company is worth the steady-state multiple of its earnings. Code applies this to turn your cases into a value.",
        "required_return": k,
        "market_required_return": market_k,
        "risk_adjustment": risk,
        "dividend_yield": inputs["dividend_yield"],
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
        "base_rates_from_kea_history": BASE_RATES,
        "how_multiples_moved_in_this_test_set": sample,
    }


if __name__ == "__main__":
    import sys
    main(*sys.argv[1:2])
