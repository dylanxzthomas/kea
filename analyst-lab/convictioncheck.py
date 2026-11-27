"""Conviction on the implied return, measured on the ratings already stored.

  python convictioncheck.py

The old rule asked whether a fixed-threshold label held under three market
calibrations. The label a reader sees now comes from rank, so that check
tested something no reader sees. The new rule (backend/analyst/conviction.py,
conviction_by_implied_return) asks instead whether the implied return sits
further from the required return than the calibrations disagree, whether the
base case alone agrees, and whether the challengers moved it by more than
that same spread.

Fixed before running: this is a consistency change and is adopted either
way. What is reported is how the levels fall on the 30 tuning companies (four
roles), the 30 hold-out companies (one analyst) and the three memos, against
the old rule. If more than 80% of any set lands on one level, that is
recorded as a weakness, since a level nearly everyone gets says little. The
old rule put 26 of 30 hold-out companies on high. No model is called.
"""
from __future__ import annotations

import json
import sys
from collections import Counter
from pathlib import Path

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB.parent))

from backend.analyst import conviction, ratings, risk  # noqa: E402

import key  # noqa: E402

SPREAD = round(risk.market_required_return(key.MARKET["multiple"], advantage_years=20)
               - risk.market_required_return(key.MARKET["multiple"], advantage_years=10), 4)


def fresh(calc: dict) -> dict:
    """Recalculate from the stored cases so the implied returns are there."""
    cases = [{k: c[k] for k in ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years")} for c in calc["cases"]]
    price = calc["multiple_of_those_earnings_today"]   # with earnings of 1 a share, the price is the multiple
    return ratings.evaluate({"earnings_basis": "reported", "cases": cases}, share_price=price, required_return=calc["required_return"],
                            reported_earnings_per_share=1.0, revenue_per_share=None)


def level(calc: dict, lead_calc: dict | None, figure_problems: int) -> dict:
    out = fresh(calc)
    base = next((c for c in out["cases"] if c["name"] == "base"), out["cases"][0])
    return conviction.conviction_by_implied_return(
        implied_return=out["implied_annual_return"], required_return=calc["required_return"], base_case_implied_return=base["implied_return"],
        cases=out["cases"], figure_problems=figure_problems, calibration_spread=SPREAD,
        lead_implied_return=fresh(lead_calc)["implied_annual_return"] if lead_calc and lead_calc.get("cases") else None)


def main() -> None:
    old = {}
    for name in ("2026-11-25-r3.json", "2026-11-25-holdout.json"):
        for entry in json.loads((LAB / "track-record" / name).read_text())["entries"]:
            old[entry["cik"]] = entry["conviction"]["level"] if isinstance(entry.get("conviction"), dict) else entry.get("conviction")
    result = {"calibration_spread": SPREAD, "sets": {}}
    for label, folder, companies in (("tuning, four roles", "four-sonnet", "companies.json"), ("hold-out, one analyst", "holdout-sonnet", "companies-holdout.json")):
        new_levels, old_levels, failed = [], [], Counter()
        for company in json.loads((LAB / companies).read_text())["companies"]:
            path = LAB / "runs" / folder / f'{company["cik"]}-r1.json'
            if not path.exists():
                continue
            record = json.loads(path.read_text())
            final = (record["outputs"]["final"] or {}).get("calculated_by_code") or {}
            if not final.get("cases"):
                continue
            lead = ((record["outputs"].get("lead") or {}).get("calculated_by_code")) if "lead" in record["outputs"] else None
            problems = len(((record.get("figure_check") or {}).get("problems")) or [])
            got = level(final, lead, problems)
            new_levels.append(got["level"])
            old_levels.append(old.get(company["cik"]))
            failed.update(got["failed"])
        result["sets"][label] = {"companies": len(new_levels), "old_rule": dict(Counter(old_levels)), "new_rule": dict(Counter(new_levels)),
                                 "largest_share_on_one_level": round(max(Counter(new_levels).values()) / len(new_levels), 2),
                                 "checks_failed": dict(failed)}
    memos = {}
    for folder, ticker in (("memos-v3", "NVDA"), ("memos-v1", "WING"), ("memos-v1", "RIVN")):
        record = json.loads((LAB / folder / f"{ticker}.json").read_text())
        got = level(record["calculated"], record["lead"].get("calculated_by_code"), len(record["checks"]["2_figures"]["problems"]))
        memos[ticker] = {"old_rule": record["conviction"]["level"], "new_rule": got["level"], "failed": got["failed"]}
    result["memos"] = memos
    (LAB / "conviction-check.json").write_text(json.dumps(result, indent=1))
    print(json.dumps(result, indent=1))


if __name__ == "__main__":
    main()
