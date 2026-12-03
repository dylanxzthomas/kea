"""Base rates from Kea's own stored history. Figures only, no model.

For every company with ten years of annual figures, compare its first five
years with its second five: how much of its growth and its return on equity
carried over. This is real history the analysts' inputs can be checked
against. The companies are today's survivors, mostly large, so persistence
is overstated; use it as an upper guide.
"""
from __future__ import annotations

import json
import statistics
from pathlib import Path

import evidence

LAB = Path(__file__).resolve().parent


def _cagr(first, last, years):
    if first is None or last is None or first <= 0 or last <= 0:
        return None
    return (last / first) ** (1 / years) - 1


def _bucket(value, edges, names):
    for edge, name in zip(edges, names):
        if value < edge:
            return name
    return names[-1]


GROWTH_EDGES, GROWTH_NAMES = (0.0, 0.05, 0.10, 0.20, 0.40), ("shrinking", "0 to 5%", "5 to 10%", "10 to 20%", "20 to 40%", "over 40%")
RETURN_EDGES, RETURN_NAMES = (0.10, 0.20, 0.35), ("under 10%", "10 to 20%", "20 to 35%", "over 35%")


def build() -> dict:
    growth, returns = {}, {}
    used = 0
    for meta in evidence.issuers():
        annual = evidence.financials(meta["cik"])["annual"]
        if len(annual) < 10:
            continue
        used += 1
        a, m, z = annual[0], annual[4], annual[9]
        early, late = _cagr(a["revenue"], m["revenue"], 4), _cagr(annual[5]["revenue"], z["revenue"], 4)
        if early is not None and late is not None:
            growth.setdefault(_bucket(early, GROWTH_EDGES, GROWTH_NAMES), []).append((early, late))
        def roe(row):
            return row["net_income"] / row["equity"] if row["net_income"] is not None and row["equity"] and row["equity"] > 0 else None
        r_mid, r_end = roe(m), roe(z)
        if r_mid is not None and r_end is not None:
            returns.setdefault(_bucket(r_mid, RETURN_EDGES, RETURN_NAMES), []).append((r_mid, r_end))
    growth_table = {}
    for name in GROWTH_NAMES:
        rows = growth.get(name, [])
        if len(rows) >= 5:
            later = [l for _, l in rows]
            growth_table[name] = {
                "companies": len(rows), "median_growth_in_the_next_five_years": round(statistics.median(later), 3),
                "share_that_grew_at_least_as_fast_again": round(sum(l >= e for e, l in rows) / len(rows), 2),
                "share_that_then_grew_under_5pct": round(sum(l < 0.05 for l in later) / len(rows), 2)}
    return_table = {}
    for name in RETURN_NAMES:
        rows = returns.get(name, [])
        if len(rows) >= 5:
            later = [l for _, l in rows]
            return_table[name] = {
                "companies": len(rows), "median_return_on_equity_five_years_later": round(statistics.median(later), 3),
                "share_still_above_20pct": round(sum(l >= 0.20 for l in later) / len(rows), 2),
                "share_below_10pct": round(sum(l < 0.10 for l in later) / len(rows), 2)}
    return {
        "what_this_is": "How revenue growth and return on equity carried over from one five-year stretch to the next, across the companies in Kea's store with ten years of figures. Real history, calculated by code.",
        "caution": "These are companies that survived and are listed today, mostly large, over one ten-year period. Failures are missing, so persistence is overstated. Return on equity is distorted where buybacks have shrunk equity.",
        "companies_used": used,
        "revenue_growth_in_the_first_five_years": growth_table,
        "return_on_equity_at_the_midpoint": return_table,
    }


if __name__ == "__main__":
    out = build()
    (LAB / "base_rates.json").write_text(json.dumps(out, indent=1))
    print(json.dumps(out, indent=1))
