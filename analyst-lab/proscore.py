"""Score the driver-first run against the conditions fixed in docs/ANALYST-BUILD-PLAN.md.

  python proscore.py          # conditions 1 to 4 and the reported items; no model call
  python proscore.py judge    # condition 5: a blind judge on another model family
"""
from __future__ import annotations

import json
import random
import sys
from pathlib import Path

import convictioncheck
import providers

LAB = Path(__file__).resolve().parent
NEW, OLD, WORK = LAB / "memos-v5", LAB / "memos-v4", LAB / "memos-work"
TICKERS = ("NVDA", "WING", "RIVN", "GOOGL", "AAPL", "LRCX")
SPREAD = convictioncheck.SPREAD

JUDGE = """You are a portfolio manager at a large fund. Two analysts each wrote a memo on the same company, on the same day, at the same share price. You must decide which memo you would rather rely on when putting capital at risk.

Judge how well each memo supports its own call: whether it identifies what actually decides the company's value, how specific and well-evidenced its reasoning is, whether its cases follow from the evidence, and how honestly it deals with what could make it wrong. Do not reward length, and do not prefer a memo because of which rating it reaches.

Reply with one JSON object and nothing else: {"better": "A" or "B", "why": "two or three sentences", "weakest_point_of_the_better_memo": "one sentence"}"""


def load(folder: Path, name: str) -> dict | None:
    path = folder / f"{name}.json"
    return json.loads(path.read_text()) if path.exists() else None


def implied(record: dict) -> float:
    return convictioncheck.fresh(record["calculated"])["implied_annual_return"]


def cost(cik: str) -> dict:
    """Everything spent on this company for the driver-first memo, including reading and news done under the wider setup."""
    out = {"reading": 0.0, "news": 0.0, "drivers": 0.0, "memo roles, both runs": 0.0}
    for line in providers.LEDGER.read_text().splitlines():
        row = json.loads(line) if line.strip() else {}
        if row.get("cik") != cik or row.get("setup") not in ("memo-drivers", "memo-wide"):
            continue
        role = str(row["role"])
        if role.startswith("read:"):
            out["reading"] += row["cost_usd"]
        elif role.startswith("news"):
            out["news"] += row["cost_usd"]
        elif role.startswith(("driver", "blind")):
            out["drivers"] += row["cost_usd"]
        elif row["setup"] == "memo-drivers":
            out["memo roles, both runs"] += row["cost_usd"]
    out = {k: round(v, 2) for k, v in out.items()}
    out["one memo"] = round(out["reading"] + out["news"] + out["drivers"] + out["memo roles, both runs"] / 2, 2)
    return out


def score() -> dict:
    companies = {}
    for ticker in TICKERS:
        a, b = load(NEW, f"{ticker}-a"), load(NEW, f"{ticker}-b")
        if not a or not b:
            continue
        steps = a["driver_steps"]
        history = steps["history"]["drivers"]
        long_series = [name for name, h in history.items() if h["quarters_found"] >= 8]
        verdicts = {name: h["moved_with_results"].get("verdict") for name, h in history.items()}
        sweep = {u for n in json.loads((WORK / f'{a["cik"]}.memo-wide.news.json').read_text())["items"] for u in [s["url"] for s in n["sources"]]}
        research_urls = {u for r in steps["research"] for u in r["urls"]}
        old = load(OLD, ticker)
        ia, ib = implied(a), implied(b)
        companies[ticker] = {
            "1_checks": {v: {k: c["pass"] for k, c in r["checks"].items()} for v, r in (("a", a), ("b", b))},
            "drivers_named": [d["name"] for d in steps["map"]["drivers"]],
            "drivers_in_final_memo": {v: [d.get("name") for d in r["final"]["memo"].get("drivers") or []] for v, r in (("a", a), ("b", b))},
            "2_drivers_with_eight_or_more_verified_quarters": long_series,
            "history_verdicts": verdicts,
            "history_readings": {"kept": steps["history"]["readings_kept"], "rejected": steps["history"]["readings_rejected"], "releases": steps["history"]["releases_read"]},
            "3_driver_check": {v: r["checks"]["5_drivers"]["pass"] for v, r in (("a", a), ("b", b))},
            "unknowable_drivers": {v: [d.get("name") for d in r["final"]["memo"].get("drivers") or [] if d.get("unknowable")] for v, r in (("a", a), ("b", b))},
            "4_implied_return": {"a": ia, "b": ib, "difference": round(abs(ia - ib), 4), "within_spread": abs(ia - ib) < SPREAD},
            "4_conviction": {"a": (a["conviction"] or {}).get("level"), "b": (b["conviction"] or {}).get("level")},
            "fixed_threshold_rating": {"a": a["rating"], "b": b["rating"]},
            "required_return": a["calculated"]["required_return"],
            "research": {"items": sum(r["items"] for r in steps["research"]), "corroborated": sum(r["corroborated"] for r in steps["research"]),
                         "sources": len(research_urls), "sources_not_in_the_general_sweep": len(research_urls - sweep),
                         "directions": {r["driver"]: (r["reading"] or {}).get("direction") for r in steps["research"]}},
            "blind_spots": {"items": len(steps["blind_spots"]["items"]), "gaps": len(steps["blind_spots"]["gaps"]),
                            "driver_to_add": (steps["blind_spots"]["driver_to_add"] or {}).get("name"),
                            "driver_to_drop": (steps["blind_spots"]["driver_to_drop"] or {}).get("name")},
            "before": None if not old else {"implied_return": implied(old), "conviction": (old["conviction"] or {}).get("level"), "rating": old["rating"]},
            "documents": len(a["documents"]), "has_earnings_calls": any(d["kind"] == "earnings-call" for d in a["documents"]),
            "cost_usd": cost(a["cik"]),
        }
    done = len(companies) == len(TICKERS)
    passed = {
        "1": done and all(all(c.values()) for v in companies.values() for c in v["1_checks"].values()),
        "2": sum(len(v["2_drivers_with_eight_or_more_verified_quarters"]) >= 2 for v in companies.values()) >= 4,
        "3": done and all(all(v["3_driver_check"].values()) for v in companies.values()),
        "4": done and all(v["4_implied_return"]["within_spread"] and v["4_conviction"]["a"] == v["4_conviction"]["b"] for v in companies.values()),
    }
    return {"calibration_spread": SPREAD, "complete": done, "conditions_passed": passed, "companies": companies}


def _shown(record: dict) -> str:
    """What a reader of the memo would see: the call, the memo block and the cases. Internal ids and cost are left out."""
    final = record["final"]
    calc = record["calculated"]
    return json.dumps({"rating_calculated_from_the_cases": record["rating"], "conviction": (record["conviction"] or {}).get("level"),
                       "share_price": record["share_price"], "required_return": calc.get("required_return"),
                       "expected_annual_return_three_years": calc.get("expected_annual_return"),
                       "summary": final.get("summary"), "memo": final.get("memo"), "cases": (final.get("scenarios") or {}).get("cases")}, indent=1)


def judge() -> dict:
    """Each pair is judged twice with the order swapped; a memo is preferred only if it wins both."""
    path = LAB / "pro-judge.json"
    if path.exists():
        return json.loads(path.read_text())
    rng, out = random.Random(20261126), {}
    for ticker in ("NVDA", "WING", "RIVN"):
        old, new = load(OLD, ticker), load(NEW, f"{ticker}-a")
        votes = []
        for order in rng.sample([("old", "new"), ("new", "old")], 2):
            memos = {"old": _shown(old), "new": _shown(new)}
            task = f"COMPANY: {new['company']}\n\nMEMO A\n{memos[order[0]]}\n\nMEMO B\n{memos[order[1]]}"
            tag = {"setup": "memo-drivers", "cik": new["cik"], "repeat": 1, "role": "judge", "attempt": len(votes) + 1}
            reply = {}
            for _ in range(2):   # a reasoning model can spend its whole allowance thinking; allow room and one retry
                try:
                    reply = providers.parse_json(providers.call("deepseek-pro", JUDGE, task, tag=tag, max_tokens=20000))
                    break
                except ValueError:
                    continue
            pick = order[0] if reply.get("better") == "A" else order[1] if reply.get("better") == "B" else None
            votes.append({"shown_first": order[0], "picked": pick, "why": reply.get("why"), "weakest_point": reply.get("weakest_point_of_the_better_memo")})
        out[ticker] = {"votes": votes, "prefers_new": all(v["picked"] == "new" for v in votes)}
    result = {"judge": "deepseek-pro", "companies": out, "condition_5_passed": sum(v["prefers_new"] for v in out.values()) >= 2}
    path.write_text(json.dumps(result, indent=1))
    return result


if __name__ == "__main__":
    result = score()
    if sys.argv[1:] == ["judge"]:
        result["judge"] = judge()
        result["conditions_passed"]["5"] = result["judge"]["condition_5_passed"]
    (LAB / "pro-result.json").write_text(json.dumps(result, indent=1))
    print(json.dumps(result["conditions_passed"]), "complete" if result["complete"] else "INCOMPLETE")
