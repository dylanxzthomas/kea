"""How much does a rating move when the required return moves, and does an
implied return fix it?

  python sensitivity.py

The problem. The rating compares an expected three-year return with the
company's required return. The required return enters twice: as the hurdle,
and inside the value the stock is assumed to reach, because a steady business
is worth 1 / required return times its earnings. So a small change in a
number that is only a convention can move the rating a long way. On the
Nvidia trial memo two points moved Strong Buy to Avoid.

The alternative. The implied return is the yearly return today's price
offers if the cases hold: the discount rate at which the weighted value of
the cases equals the price. No required return goes into it. The rating is
then implied return minus required return, on the same thresholds, so a
change in the required return moves the gap by exactly that much.

This uses the cases already stored for the 30 tuning companies, the 30
hold-out companies and the three researched memos. No model is called.

Fixed before running:

  Measure 1. Under the current method, how many of the 63 ratings move two
             or more steps when the required return is one point lower
             against one point higher.
  Measure 2. The same under the implied-return method.
  Condition A. An implied return is found for all 63.
  Condition B. The two methods rank the 63 companies alike: rank
             correlation of their gaps of 0.90 or more. The ordering is what
             the hold-out test checked, so the fix must not disturb it.

  If A and B pass, the implied return becomes the basis of the rating, and
  the holding-period returns stay as a secondary view. If either fails, the
  current method stays and the memo shows the sensitivity beside the rating.
  Run once.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

LAB = Path(__file__).resolve().parent
sys.path.insert(0, str(LAB.parent))

from backend.analyst import conviction, ratings, value_model  # noqa: E402

STEPS = ["Strong Avoid", "Avoid", "Hold", "Buy", "Strong Buy"]


def stored() -> list[dict]:
    out = []
    for folder, ciks_file in (("four-sonnet", "companies.json"), ("holdout-sonnet", "companies-holdout.json")):
        for company in json.loads((LAB / ciks_file).read_text())["companies"]:
            path = LAB / "runs" / folder / f'{company["cik"]}-r1.json'
            if path.exists():
                calc = (json.loads(path.read_text())["outputs"]["final"] or {}).get("calculated_by_code") or {}
                if calc.get("cases"):
                    out.append({"name": company["name"], "set": folder, **calc})
    for folder, ticker in (("memos-v3", "NVDA"), ("memos-v1", "WING"), ("memos-v1", "RIVN")):
        record = json.loads((LAB / folder / f"{ticker}.json").read_text())
        out.append({"name": record["company"], "set": "memo", **record["calculated"]})
    return out


def main() -> None:
    rows = []
    for calc in stored():
        multiple, k = calc["multiple_of_those_earnings_today"], calc["required_return"]
        cases = [(c["name"], c["weight"], c["earnings_growth"], c["return_on_new_investment"], c["advantage_years"]) for c in calc["cases"]]

        def current(rate: float) -> float:
            return ratings.expected_return(multiple, 1.0, cases, rate, 3) - rate

        implied = value_model.implied_return(multiple, [c[1:] for c in cases])
        row = {"name": calc["name"], "set": calc["set"], "required_return": k, "current_gap": round(current(k), 4), "implied_return": implied,
               "implied_gap": None if implied is None else round(implied - k, 4),
               "current_labels": [ratings.rating_for(current(k + d)) for d in (-0.01, 0.0, 0.01)]}
        if implied is not None:
            row["implied_labels"] = [ratings.rating_for(implied - (k + d)) for d in (-0.01, 0.0, 0.01)]
        rows.append(row)

    def swing(labels: list[str]) -> int:
        return abs(STEPS.index(labels[0]) - STEPS.index(labels[-1]))

    found = [r for r in rows if r["implied_return"] is not None]
    spearman = conviction.spearman({r["name"]: r["current_gap"] for r in found}, {r["name"]: r["implied_gap"] for r in found})
    result = {
        "companies": len(rows),
        "measure_1_current_moves_two_or_more_steps": sum(swing(r["current_labels"]) >= 2 for r in rows),
        "current_moves_one_step": sum(swing(r["current_labels"]) == 1 for r in rows),
        "measure_2_implied_moves_two_or_more_steps": sum(swing(r["implied_labels"]) >= 2 for r in found),
        "implied_moves_one_step": sum(swing(r["implied_labels"]) == 1 for r in found),
        "condition_a_implied_return_found_for_all": len(found) == len(rows),
        "condition_b_rank_correlation": round(spearman, 3),
        "condition_b_pass": spearman >= 0.90,
        "labels_now": {s: sum(r["current_labels"][1] == s for r in rows) for s in STEPS},
        "labels_by_implied_return": {s: sum(r["implied_labels"][1] == s for r in found) for s in STEPS},
        "label_differs_between_methods": sum(r["current_labels"][1] != r["implied_labels"][1] for r in found),
        "label_differs_by_two_or_more": sum(abs(STEPS.index(r["current_labels"][1]) - STEPS.index(r["implied_labels"][1])) >= 2 for r in found),
        "rows": rows,
    }
    (LAB / "sensitivity-result.json").write_text(json.dumps(result, indent=1))
    for key, value in result.items():
        if key != "rows":
            print(f"{key}: {value}")
    for r in rows:
        if r["set"] == "memo":
            print(r["name"], "required", r["required_return"], "current", r["current_labels"], "implied", r["implied_return"], r.get("implied_labels"))


if __name__ == "__main__":
    main()
