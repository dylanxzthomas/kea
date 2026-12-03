"""Figures-only history check of the value model. No model calls.

Specified in OVERNIGHT.md before it was run. Ranks sixty companies three
fiscal years ago using mechanical inputs and only the figures known then,
and compares the ranking with the change in market value since.
"""
from __future__ import annotations

import json
import statistics
from pathlib import Path

import sys

import conviction
import evidence
import model

LAB = Path(__file__).resolve().parent
MARKET_RETURN = 0.0672


def _premium(annual, ratios):
    """The lab's risk premium, from rows up to the start date only."""
    points = 0.0
    known = [a["net_income"] for a in annual if a["net_income"] is not None]
    losses = sum(1 for v in known if v < 0)
    if known and known[-1] < 0:
        points += 1.0
    points += 1.0 if losses >= 3 else 0.5 if losses >= 1 else 0.0
    margins = [r["operating_margin"] for r in ratios if r["operating_margin"] is not None]
    if len(margins) >= 5:
        mean = sum(margins) / len(margins)
        spread = (sum((m - mean) ** 2 for m in margins) / len(margins)) ** 0.5
        points += 1.0 if spread > 0.08 else 0.5 if spread > 0.03 else 0.0
    if any(r["revenue_growth"] is not None and r["revenue_growth"] < -0.10 for r in ratios):
        points += 0.5
    debt, operating = ratios[-1]["total_debt"], annual[-1]["operating_income"]
    if debt:
        points += 1.0 if operating is None or operating <= 0 else 0.5 if debt / operating > 4 else 0.0
    return (min(points, 4.0) - 0.5) / 100


def companies(wide: bool) -> list:
    """(name, ticker, annual rows, ratio rows) for the sixty test companies, plus every
    other stored company with pulled ratios when `wide` is set."""
    out = []
    for name in ("companies.json", "companies-holdout.json"):
        for c in json.loads((LAB / name).read_text())["companies"]:
            ev = json.loads((LAB / "evidence" / f'{c["cik"]}.json').read_text())
            out.append((c["name"], ev["company"].get("ticker") or "", ev["annual_figures"], ev["annual_ratios_calculated_by_code"]))
    if wide:
        for cik, meta in json.loads((LAB / "wider-set.json").read_text()).items():
            annual = evidence.financials(cik)["annual"]
            out.append((meta["name"], meta["ticker"], annual, evidence.derived(annual)))
    return out


def main(wide: bool = False) -> None:
    history = json.loads((LAB / "multiples_history.json").read_text())
    rows = []
    for company, ticker, annual, ratios in companies(wide):
        if True:
            c = {"name": company}
            record = history.get(ticker)
            if not record or len(annual) < 7 or len(record["ps"]) < 5:
                continue
            ps_now, ps_then = record["ps"][1], record["ps"][4]
            now, then = annual[-1], annual[-4]
            if not ps_now or not ps_then or not now["revenue"] or not then["revenue"]:
                continue
            value_then = ps_then * then["revenue"]
            realized = ps_now * now["revenue"] / value_then - 1
            past, past_ratios = annual[:-3], ratios[:-3]
            before = past[-4]["revenue"] if len(past) >= 4 else None
            trailing = (then["revenue"] / before) ** (1 / 3) - 1 if before and before > 0 else 0.04
            growth = min(max(0.5 * trailing + 0.02, 0.0), 0.25)
            roes = [r["return_on_equity"] for r in past_ratios[-3:] if r["return_on_equity"] is not None]
            roi = min(max(statistics.median(roes), 0.08), 0.50) if roes else 0.12
            margins = [r["net_margin"] for r in past_ratios[-3:] if r["net_margin"] is not None]
            earnings = then["net_income"] if then["net_income"] and then["net_income"] > 0 \
                else then["revenue"] * max(statistics.median(margins) if margins else 0.05, 0.05)
            k = MARKET_RETURN + _premium(past, past_ratios)
            expected = model.three_year_return(value_then / earnings, growth, roi, 10, k)["annual_return"]
            rows.append({"company": c["name"], "gap": expected - k, "cheapness": earnings / value_then, "realized": realized,
                         "growth": round(growth, 3), "roi": round(roi, 3)})
    gap = {r["company"]: r["gap"] for r in rows}
    cheap = {r["company"]: r["cheapness"] for r in rows}
    realized = {r["company"]: r["realized"] for r in rows}
    ordered = sorted(rows, key=lambda r: -r["gap"])
    third = len(ordered) // 3
    by_cheap = sorted(rows, key=lambda r: -r["cheapness"])

    def avg(items):
        return round(statistics.mean(r["realized"] for r in items), 3)

    def med(items):
        return round(statistics.median(r["realized"] for r in items), 3)

    out = {
        "companies": len(rows),
        "model_rank_vs_realized_spearman": conviction.spearman(gap, realized),
        "cheapness_rank_vs_realized_spearman": conviction.spearman(cheap, realized),
        "model_rank_vs_cheapness_spearman": conviction.spearman(gap, cheap),
        "model_top_third_change": {"mean": avg(ordered[:third]), "median": med(ordered[:third])},
        "model_bottom_third_change": {"mean": avg(ordered[-third:]), "median": med(ordered[-third:])},
        "cheapest_third_change": {"mean": avg(by_cheap[:third]), "median": med(by_cheap[:third])},
        "dearest_third_change": {"mean": avg(by_cheap[-third:]), "median": med(by_cheap[-third:])},
        "all_companies_change": {"mean": avg(rows), "median": med(rows)},
    }
    print(json.dumps(out, indent=1))
    print("model top third:", [(r["company"], round(r["realized"], 2)) for r in ordered[:third]])
    print("model bottom third:", [(r["company"], round(r["realized"], 2)) for r in ordered[-third:]])
    (LAB / ("history-check-wide.json" if wide else "history-check.json")).write_text(json.dumps({**out, "rows": rows}, indent=1))


if __name__ == "__main__":
    main("--wide" in sys.argv)
