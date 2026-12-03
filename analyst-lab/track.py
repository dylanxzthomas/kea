"""Freeze a set of ratings as a dated track record, and score it later.

  python track.py freeze --setup four-sonnet --date 2026-11-25
  python track.py score --record track-record/2026-11-25.json --prices later-prices.json --market-return 0.07

A frozen record is never edited. It holds each rating with the price it was
made at, the cases behind it and a hash of the evidence it was made from, so
a later score cannot be argued with.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from collections import defaultdict
from pathlib import Path

import conviction
import model
import scenarios

LAB = Path(__file__).resolve().parent
RECORDS = LAB / "track-record"
MARKET = {"multiple": 25.4, "growth": 0.06, "return_on_new_investment": 0.18}
CALIBRATIONS = (10, 15, 20)   # years of advantage assumed for an average company at the market's multiple
ORDER = ["Strong Avoid", "Avoid", "Hold", "Buy", "Strong Buy"]


def market_return_for(years: int) -> float:
    low, high = 0.03, 0.12
    for _ in range(60):
        mid = (low + high) / 2
        if model.warranted_pe(MARKET["growth"], MARKET["return_on_new_investment"], years, mid) > MARKET["multiple"]:
            low = mid
        else:
            high = mid
    return round(mid, 4)


def freeze(setup: str, date: str) -> Path:
    entries = []
    for path in sorted((LAB / "runs" / setup).glob("*-r1.json")):
        run = json.loads(path.read_text())
        final = run["outputs"].get("final")
        evidence_path = LAB / "evidence" / f'{run["cik"]}.json'
        evidence = json.loads(evidence_path.read_text())
        # Recalculate from the saved cases, so the record reflects the current model code.
        calc = scenarios.evaluate(final["scenarios"], evidence) if final and final.get("scenarios") else {}
        if not final or "by_holding_period" not in calc:
            entries.append({"cik": run["cik"], "company": run["company"], "rating": None, "reason": run["error"] or calc.get("error")})
            continue
        premium = evidence["multiple_model"]["risk_adjustment"]["premium"]
        by_calibration = {}
        for years in CALIBRATIONS:
            alt = scenarios.evaluate(final["scenarios"], evidence, required_return=round(market_return_for(years) + premium, 4))
            by_calibration[f"market_priced_for_{years}_years"] = {"required_return": alt["required_return"], "rating": alt["rating"],
                                                                 "expected_annual_return": alt["expected_annual_return"]}
        entries.append({
            "cik": run["cik"], "company": run["company"], "ticker": evidence["company"].get("ticker"),
            "share_price_usd": calc["price_levels_for_a_three_year_hold"]["share_price_today"],
            "rating": calc["rating"], "rating_horizon_years": calc["rating_horizon_years"],
            "required_return": calc["required_return"], "expected_annual_return": calc["expected_annual_return"],
            "by_holding_period": {h: {"rating": v["rating"], "expected_annual_return": v["expected_annual_return"]}
                                  for h, v in calc["by_holding_period"].items()},
            "price_levels_for_a_three_year_hold": calc["price_levels_for_a_three_year_hold"],
            "rating_under_other_calibrations": by_calibration,
            "lead_rating_before_challenges": run.get("lead_rating"),
            "earnings_basis": calc["earnings_basis"], "cases": calc["cases"],
            "summary": final.get("summary"), "would_change_view": final.get("would_change_view"), "dissent": final.get("dissent"),
            "evidence_sha256": hashlib.sha256(evidence_path.read_bytes()).hexdigest(),
        })
    add_rank_and_conviction(entries, setup)
    record = {
        "frozen_for_price_date": date, "setup": setup,
        "models": json.loads(next((LAB / "runs" / setup).glob("*-r1.json")).read_text())["models"],
        "what_this_is": "Ratings from the analyst lab on a hand-picked test set of thirty companies. A private research record, not advice. Prices are single-source closing prices.",
        "label_rule": "The label comes from the company's rank in this set by three-year expected return minus its risk-adjusted required return: top 10% Strong Buy, next 20% Buy, middle 40% Hold, next 20% Avoid, bottom 10% Strong Avoid. It does not depend on the market calibration.",
        "absolute_rating_rule": "Expected minus required return: +6 points or more Strong Buy, +2 Buy, within 2 either way Hold, -2 Avoid, -6 or worse Strong Avoid. This one moves with the market calibration.",
        "conviction_rule": "High when every fixed check passes, medium when one fails, low when two fail or growth outruns the business's own returns.",
        "entries": entries,
    }
    RECORDS.mkdir(exist_ok=True)
    out = RECORDS / f"{date}.json"
    if out.exists():
        raise SystemExit(f"{out} already exists. A frozen record is never overwritten.")
    out.write_text(json.dumps(record, indent=1))
    rated = [e for e in entries if e["rating"]]
    lines = [f"# Track record frozen for prices on {date}", "",
             f"Setup `{setup}`. {len(rated)} of {len(entries)} companies rated. Private research record, not advice.", "",
             "| Rank | Company | Price | Label (by rank) | Conviction | Expected return a year | Required return | Buy below | Avoid above | Absolute rating |",
             "|---|---|---|---|---|---|---|---|---|---|"]
    for e in sorted(rated, key=lambda e: e["rank"]):
        levels = e["price_levels_for_a_three_year_hold"]
        lines.append(f'| {e["rank"]} | {e["company"]} | ${e["share_price_usd"]:.2f} | {e["label"]} | {e["conviction"]["level"]} | '
                     f'{e["expected_annual_return"] * 100:+.1f}% | {e["required_return"] * 100:.1f}% | {levels["buy_below"] or "n/a"} | '
                     f'{levels["avoid_above"] or "n/a"} | {e["absolute_rating"]} |')
    (RECORDS / f"{date}.md").write_text("\n".join(lines) + "\n")
    return out


def add_rank_and_conviction(entries: list, setup: str) -> None:
    """Give each rated entry a label from its rank in the set, under every market
    calibration, and a conviction level from fixed checks."""
    rated = [e for e in entries if e.get("rating")]
    by_calibration = {}
    for years in CALIBRATIONS:
        key = f"market_priced_for_{years}_years"
        gaps = {e["cik"]: e["rating_under_other_calibrations"][key]["expected_annual_return"]
                - e["rating_under_other_calibrations"][key]["required_return"] for e in rated}
        by_calibration[years] = conviction.relative_labels(gaps)
    headline = {e["cik"]: e["expected_annual_return"] - e["required_return"] for e in rated}
    labels = conviction.relative_labels(headline)
    order = sorted(headline, key=lambda c: -headline[c])
    for e in rated:
        run = json.loads((LAB / "runs" / setup / f'{e["cik"]}-r1.json').read_text())
        for case in e["cases"]:
            case["annual_return_minus_required"] = round(case["annual_return"] - e["required_return"], 4)
        problems = len((run.get("figure_check") or {}).get("problems", []))
        lead = run.get("lead_rating")
        e["absolute_rating"] = e["rating"]
        e["label"] = labels[e["cik"]]
        e["rank"] = order.index(e["cik"]) + 1
        e["label_under_each_calibration"] = {f"{y}_years": by_calibration[y][e["cik"]] for y in CALIBRATIONS}
        e["conviction"] = conviction.conviction(
            labels_by_calibration=list(e["label_under_each_calibration"].values()), cases=e["cases"],
            expected_minus_required=headline[e["cik"]], figure_problems=problems,
            lead_label=lead if lead in conviction.LABELS else None,
            label=e["absolute_rating"] if lead in conviction.LABELS else None)


def score(record_path: str, prices_path: str, market_return: float) -> None:
    """Price change since the record, by rating, against the market's return over the same period.
    Dividends are not included. `prices` is {"<cik>": price}."""
    record = json.loads(Path(record_path).read_text())
    prices = json.loads(Path(prices_path).read_text())
    buckets = defaultdict(list)
    for e in record["entries"]:
        if e["rating"] and e["cik"] in prices:
            buckets[e["rating"]].append(prices[e["cik"]] / e["share_price_usd"] - 1)
    print(f'record of {record["frozen_for_price_date"]}; market return over the period {market_return:+.1%}')
    for rating in reversed(ORDER):
        changes = buckets.get(rating, [])
        if changes:
            average = sum(changes) / len(changes)
            print(f"{rating:12} {len(changes):2} companies  average {average:+.1%}  against the market {average - market_return:+.1%}  "
                  f"beat the market {sum(c > market_return for c in changes)} of {len(changes)}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    f = sub.add_parser("freeze")
    f.add_argument("--setup", required=True)
    f.add_argument("--date", required=True)
    s = sub.add_parser("score")
    s.add_argument("--record", required=True)
    s.add_argument("--prices", required=True)
    s.add_argument("--market-return", type=float, required=True)
    args = parser.parse_args()
    if args.command == "freeze":
        print("wrote", freeze(args.setup, args.date))
    else:
        score(args.record, args.prices, args.market_return)
