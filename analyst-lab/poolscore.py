"""Repeatability of the published rule: the average of two runs against the average of two other runs.

  python poolscore.py    # no model call; needs runs a, b, c and d in memos-v5/
"""
from __future__ import annotations

import itertools
import json
import sys
from pathlib import Path

import convictioncheck
from convictioncheck import SPREAD

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB.parent))
from backend.analyst import pooled  # noqa: E402

MEMOS = LAB / "memos-v5"
TICKERS = ("NVDA", "WING", "RIVN", "GOOGL", "AAPL", "LRCX")
INPUTS = ("name",) + pooled.CASE_INPUTS


def _inputs(calc: dict) -> list:
    return [{k: c[k] for k in INPUTS} for c in calc["cases"]]


def pool(records: list) -> dict:
    """The published view from these runs, by the backend rule."""
    first = records[0]["calculated"]
    runs = []
    for r in records:
        lead = r["lead"].get("calculated_by_code")
        runs.append({"cases": _inputs(r["calculated"]), "earnings_per_share": r["calculated"]["earnings_per_share_used"],
                     "figure_problems": len(r["checks"]["2_figures"]["problems"]),
                     "lead": {"cases": _inputs(lead), "earnings_per_share": lead["earnings_per_share_used"]} if lead and lead.get("cases") else None})
    out = pooled.publish(runs, share_price=records[0]["share_price"]["usd"],
                         required_return=first["required_return"], calibration_spread=SPREAD)
    return {"implied_return": out["implied_annual_return"], "conviction": out["conviction"]["level"], "failed": out["conviction"]["failed"],
            "single_runs": out["single_run_implied_returns"]}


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
