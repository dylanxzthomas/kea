"""Repeatability of the published rule: the average of two runs against the average of two other runs.

  python poolscore.py    # no model call; needs runs a, b, c and d in memos-v5/
"""
from __future__ import annotations

import itertools
import json
import sys
from pathlib import Path

import convictioncheck
from convictioncheck import SPREAD, conviction, ratings

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB.parent))
from backend.analyst import pooled  # noqa: E402

MEMOS = LAB / "memos-v5"
TICKERS = ("NVDA", "WING", "RIVN", "GOOGL", "AAPL", "LRCX")
INPUTS = ("name",) + pooled.CASE_INPUTS


def _evaluate(cases: list, price: float, eps: float, required: float) -> dict:
    return ratings.evaluate({"earnings_basis": "reported", "cases": cases}, share_price=price, required_return=required,
                            reported_earnings_per_share=eps, revenue_per_share=None)


def _inputs(calc: dict) -> list:
    return [{k: c[k] for k in INPUTS} for c in calc["cases"]]


def pool(records: list) -> dict:
    """The published view from these runs."""
    first = records[0]["calculated"]
    price, required = first["multiple_of_those_earnings_today"] * first["earnings_per_share_used"], first["required_return"]
    out = _evaluate(pooled.average_cases([_inputs(r["calculated"]) for r in records]), price,
                    pooled.average_starting_earnings([r["calculated"]["earnings_per_share_used"] for r in records]), required)
    leads = [r["lead"].get("calculated_by_code") for r in records]
    lead = None
    if all(l and l.get("cases") for l in leads):
        lead = _evaluate(pooled.average_cases([_inputs(l) for l in leads]), price,
                         pooled.average_starting_earnings([l["earnings_per_share_used"] for l in leads]), required)["implied_annual_return"]
    base = next(c for c in out["cases"] if c["name"] == "base")
    single = [convictioncheck.fresh(r["calculated"])["implied_annual_return"] for r in records]
    got = conviction.conviction_by_implied_return(
        implied_return=out["implied_annual_return"], required_return=required, base_case_implied_return=base["implied_return"],
        cases=out["cases"], figure_problems=sum(len(r["checks"]["2_figures"]["problems"]) for r in records),
        calibration_spread=SPREAD, lead_implied_return=lead)
    got = pooled.with_agreement(got, pooled.runs_agree(single, SPREAD))
    return {"implied_return": out["implied_annual_return"], "conviction": got["level"], "failed": got["failed"], "single_runs": single}


def score() -> dict:
    companies = {}
    for ticker in TICKERS:
        runs = {v: json.loads((MEMOS / f"{ticker}-{v}.json").read_text()) for v in "abcd" if (MEMOS / f"{ticker}-{v}.json").exists()}
        if len(runs) < 4:
            continue
        first, second = pool([runs["a"], runs["b"]]), pool([runs["c"], runs["d"]])
        diff = round(abs(first["implied_return"] - second["implied_return"]), 4)
        other = {}
        for x, y in (("ac", "bd"), ("ad", "bc")):
            p, q = pool([runs[v] for v in x]), pool([runs[v] for v in y])
            other[f"{x} against {y}"] = {"difference": round(abs(p["implied_return"] - q["implied_return"]), 4), "conviction": [p["conviction"], q["conviction"]]}
        singles = {v: convictioncheck.fresh(r["calculated"])["implied_annual_return"] for v, r in runs.items()}
        companies[ticker] = {
            "a and b": first, "c and d": second, "difference": diff,
            "passes": diff < SPREAD and first["conviction"] == second["conviction"],
            "all four": pool(list(runs.values())),
            "single_runs": singles, "single_run_range": round(max(singles.values()) - min(singles.values()), 4),
            "single_run_conviction": {v: (r["conviction"] or {}).get("level") for v, r in runs.items()},
            "single_run_pairs_that_would_pass": sum(abs(singles[x] - singles[y]) < SPREAD and runs[x]["conviction"]["level"] == runs[y]["conviction"]["level"]
                                                    for x, y in itertools.combinations(runs, 2)),
            "other_splits_reported_only": other,
            "checks_pass_on_new_runs": {v: all(c["pass"] for c in runs[v]["checks"].values()) for v in "cd"},
        }
    result = {"calibration_spread": SPREAD, "complete": len(companies) == len(TICKERS),
              "passed": len(companies) == len(TICKERS) and all(c["passes"] for c in companies.values()), "companies": companies}
    (LAB / "pool-result.json").write_text(json.dumps(result, indent=1))
    return result


if __name__ == "__main__":
    r = score()
    print("passed" if r["passed"] else "FAILED" if r["complete"] else "INCOMPLETE")
    for t, c in r["companies"].items():
        print(t, c["passes"], c["a and b"]["implied_return"], c["a and b"]["conviction"], "|", c["c and d"]["implied_return"], c["c and d"]["conviction"], "| diff", c["difference"])
