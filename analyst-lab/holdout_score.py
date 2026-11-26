"""Score the hold-out run against the pass conditions fixed before it ran (OVERNIGHT.md)."""
from __future__ import annotations

import json
from pathlib import Path

import conviction
import scenarios
import track

LAB = Path(__file__).resolve().parent
SETUP = "holdout-sonnet"


def main() -> None:
    companies = json.loads((LAB / "companies-holdout.json").read_text())
    first, second = {}, {}
    for path in (LAB / "runs" / SETUP).glob("*.json"):
        run = json.loads(path.read_text())
        (first if run["repeat"] == 1 else second)[run["cik"]] = run

    def calc(run, required=None):
        final = run["outputs"].get("final") or {}
        evidence = json.loads((LAB / "evidence" / f'{run["cik"]}.json').read_text())
        out = scenarios.evaluate(final.get("scenarios"), evidence, required_return=required) if final.get("scenarios") else {"error": run.get("error")}
        return out, evidence

    rated, gaps, gaps10, gaps20, fast, cases = {}, {}, {}, {}, [], {}
    for cik, run in first.items():
        out, evidence = calc(run)
        if "by_holding_period" not in out:
            continue
        rated[cik] = run
        gaps[cik] = out["expected_annual_return"] - out["required_return"]
        premium = evidence["multiple_model"]["risk_adjustment"]["premium"]
        for years, store in ((10, gaps10), (20, gaps20)):
            k = round(track.market_return_for(years) + premium, 4)
            store[cik] = calc(run, k)[0]["expected_annual_return"] - k
        base = next((c for c in out["cases"] if c["name"] == "base"), out["cases"][0])
        record = [r["revenue_growth"] for r in evidence["annual_ratios_calculated_by_code"] if r["revenue_growth"] is not None]
        if record and base["earnings_growth"] > max(record):
            fast.append((run["company"], base["earnings_growth"], round(max(record), 3)))
        cases[cik] = out["cases"]
    labels = conviction.relative_labels(gaps)
    labels10, labels20 = conviction.relative_labels(gaps10), conviction.relative_labels(gaps20)
    figures = [run["figure_check"]["counts"] for run in rated.values()]
    total = sum(sum(f.values()) for f in figures)
    wrong, untraceable = sum(f["wrong"] for f in figures), sum(f["untraceable"] for f in figures)
    within = []
    for cik, run in second.items():
        out, _ = calc(run)
        if cik not in gaps or "by_holding_period" not in out:
            within.append((run["company"], None))
            continue
        again = conviction.relative_labels({**gaps, cik: out["expected_annual_return"] - out["required_return"]})[cik]
        within.append((run["company"], abs(conviction.LABELS.index(again) - conviction.LABELS.index(labels[cik])), labels[cik], again))
    fragile_high = []
    for cik in rated:
        for case in cases[cik]:
            case["annual_return_minus_required"] = 0.0
        level = conviction.conviction(labels_by_calibration=[labels10[cik], labels[cik], labels20[cik]], cases=cases[cik],
                                      expected_minus_required=gaps[cik], figure_problems=len(rated[cik]["figure_check"]["problems"]))["level"]
        if conviction.fragile(cases[cik]) and level == "high":
            fragile_high.append(rated[cik]["company"])
    rho = conviction.spearman(gaps10, gaps20)
    repeat_ok = sum(1 for w in within if w[1] is not None and w[1] <= 1)
    results = [
        ("1 companies rated", f"{len(rated)} of {len(companies['companies'])}", len(rated) >= 28),
        ("2 wrong figures", f"{wrong} of {total}", wrong == 0),
        ("3 untraceable figures", f"{untraceable} of {total} ({100 * untraceable / max(total, 1):.1f}%)", untraceable / max(total, 1) < 0.02),
        ("4 rank order stable across calibration", f"Spearman {rho}", rho >= 0.90),
        ("5 base growth above anything in the record", f"{len(fast)} of {len(rated)} {fast}", len(fast) <= 3),
        ("6 repeat run within one step", f"{repeat_ok} of {len(within)}", repeat_ok >= 9),
        ("7 fragile cases given high conviction", f"{len(fragile_high)} {fragile_high}", not fragile_high),
    ]
    for name, value, ok in results:
        print(f'{"PASS" if ok else "FAIL"}  {name}: {value}')
    same10_20 = sum(labels10[c] == labels20[c] for c in rated)
    print(f"labels identical at 10 and 20 year calibration: {same10_20} of {len(rated)}")
    print("not rated:", [(r["company"], (r["error"] or "")[:80]) for c, r in first.items() if c not in rated])
    print("repeat detail:", within)
    for cik in sorted(rated, key=lambda c: -gaps[c]):
        print(f'  {rated[cik]["company"]:28} {labels[cik]:12} gap {gaps[cik] * 100:+5.1f}')
    (LAB / "holdout-result.json").write_text(json.dumps(
        {"setup": SETUP, "conditions": [{"condition": n, "result": v, "passed": ok} for n, v, ok in results]}, indent=1))


if __name__ == "__main__":
    main()
