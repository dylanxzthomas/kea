"""Run one setup over a set of companies.

  python run.py --setup four-sonnet --set pilot
  python run.py --setup four-sonnet --set all --repeats 3 --repeat-set repeat

Each run writes runs/<setup>/<cik>-r<n>.json and is skipped if it exists.
"""
from __future__ import annotations

import argparse
import json
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import providers
import roles
import scenarios
from check import check_figures

LAB = Path(__file__).resolve().parent

# name -> shape and the model for each role. Edit freely; nothing else depends on the names.
SETUPS = {
    "dry-run":      {"shape": "four",   "models": {"lead": "fake", "checker": "fake", "chair": "fake"}},
    # Stage B: team shape, everything on one mid-tier model.
    "single-sonnet": {"shape": "single", "models": {"lead": "sonnet"}},
    "holdout-sonnet": {"shape": "single", "models": {"lead": "sonnet"}},   # the hold-out set only; run once
    "single-opus":   {"shape": "single", "models": {"lead": "opus"}},
    "single-dspro":  {"shape": "single", "models": {"lead": "deepseek-pro"}},
    "single-haiku":  {"shape": "single", "models": {"lead": "haiku"}},
    "four-sonnet":  {"shape": "four",   "models": {"lead": "sonnet", "checker": "sonnet", "chair": "sonnet"}},
    "six-sonnet":   {"shape": "six",    "models": {"lead": "sonnet", "seat": "sonnet", "chair": "sonnet"}},
    # Stage C: model per role on the four-role team (rename the shape if another one wins stage B).
    "four-mixed":       {"shape": "four", "models": {"lead": "deepseek-pro", "checker": "sonnet", "chair": "sonnet"}},
    "four-cheap":       {"shape": "four", "models": {"lead": "haiku", "checker": "haiku", "chair": "haiku"}},
    "four-mixed-claude": {"shape": "four", "models": {"lead": "sonnet", "checker": "haiku", "chair": "opus"}},
    "four-dspro-lead":  {"shape": "four", "models": {"lead": "deepseek-pro", "checker": "haiku", "chair": "sonnet"}},
    "four-qwen-lead":   {"shape": "four", "models": {"lead": "qwen-max", "checker": "haiku", "chair": "sonnet"}},
    "four-cross-check": {"shape": "four", "models": {"lead": "sonnet", "checker": "deepseek-flash", "chair": "sonnet"}},
    "four-cheap-mixed": {"shape": "four", "models": {"lead": "deepseek-flash", "checker": "qwen-flash", "chair": "haiku"}},
}


def run_one(setup: str, cik: str, repeat: int) -> dict:
    spec = SETUPS[setup]
    out_path = LAB / "runs" / setup / f"{cik}-r{repeat}.json"
    if out_path.exists():
        return json.loads(out_path.read_text())
    evidence = json.loads((LAB / "evidence" / f"{cik}.json").read_text())
    shared = roles.shared_block(evidence)
    calls = []

    def ask(role: str, model: str, task: str, effort: str) -> dict:
        tag = {"setup": setup, "cik": cik, "repeat": repeat, "role": role}
        for attempt in (1, 2):
            text = providers.call(model, shared, task, tag={**tag, "attempt": attempt}, effort=effort)
            try:
                parsed = providers.parse_json(text)
                if "scenarios" in parsed:  # code turns the stated cases into returns and a rating
                    parsed["calculated_by_code"] = scenarios.evaluate(parsed["scenarios"], evidence)
                calls.append(role)
                return parsed
            except ValueError:
                continue
        raise providers.ProviderError(f"{role} on {model} did not return valid JSON twice.")

    started = time.time()
    try:
        result = roles.run_shape(spec["shape"], spec["models"], evidence, ask)
        error = None
    except (providers.ProviderError, providers.BudgetExceeded) as exc:
        if isinstance(exc, providers.BudgetExceeded):
            raise
        result, error = {"final": None}, str(exc)
    final = result.get("final") or {}

    def rated(case):
        case = case or {}
        return (case.get("calculated_by_code") or {}).get("rating") or case.get("rating")

    record = {
        "setup": setup, "shape": spec["shape"], "models": spec["models"], "cik": cik,
        "company": evidence["company"].get("short_name"), "repeat": repeat, "error": error,
        "rating": rated(final), "rating_stated": final.get("rating"),
        "expected_return": (final.get("calculated_by_code") or {}).get("expected_annual_return"),
        "by_holding_period": {h: v["rating"] for h, v in ((final.get("calculated_by_code") or {}).get("by_holding_period") or {}).items()},
        "price_levels": (final.get("calculated_by_code") or {}).get("price_levels_for_a_three_year_hold"), "seconds": round(time.time() - started, 1),
        # Analysts may also cite numbers code calculated from their own cases.
        "figure_check": check_figures(final.get("figures_cited"),
                                      {**evidence, "_calculated": [c.get("calculated_by_code") for c in (result.get("lead"), final) if c]})
        if final else None,
        "lead_rating": rated(result.get("lead")),
        "outputs": result,
    }
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(record, indent=1))
    return record


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--setup", required=True, choices=sorted(SETUPS))
    parser.add_argument("--set", default="pilot", help="pilot, repeat, all, or comma-separated CIKs")
    parser.add_argument("--repeats", type=int, default=1, help="extra runs apply to --repeat-set only")
    parser.add_argument("--repeat-set", default="repeat")
    parser.add_argument("--workers", type=int, default=4)
    parser.add_argument("--companies", default="companies.json", help="which company set file to read")
    args = parser.parse_args()
    test = json.loads((LAB / args.companies).read_text())

    def pick(name: str) -> list[str]:
        if name == "all":
            return [c["cik"] for c in test["companies"]]
        return test[name] if name in test else name.split(",")

    jobs = [(cik, 1) for cik in pick(args.set)]
    jobs += [(cik, n) for n in range(2, args.repeats + 1) for cik in pick(args.repeat_set)]
    before = providers.spent()
    with ThreadPoolExecutor(args.workers) as pool:
        records = list(pool.map(lambda job: run_one(args.setup, *job), jobs))
    for r in records:
        fc = r["figure_check"] or {"counts": {}, "total": 0}
        print(f'{r["company"]:18} r{r["repeat"]}  {str(r["rating"]):13} figures {fc["total"]:3} '
              f'wrong {fc["counts"].get("wrong", 0)} untraceable {fc["counts"].get("untraceable", 0)}  {r["seconds"]:6.1f}s'
              + (f'  ERROR {r["error"]}' if r["error"] else ""))
    print(f"spent this run ${providers.spent() - before:.4f}; total ${providers.spent():.4f} of ${providers.budget():.2f} cap")


if __name__ == "__main__":
    main()
