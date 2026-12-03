"""Blind grading of finished runs, and the summary table.

  python grade.py --setup four-sonnet --grader deepseek-pro
  python grade.py --report

The grader sees only the final case and the evidence file, never the setup
name or the models used. Use a grader from a model family the setup did not use.
"""
from __future__ import annotations

import argparse
import json
from collections import defaultdict
from pathlib import Path

import providers
import roles
from check import check_figures

LAB = Path(__file__).resolve().parent

RUBRIC = """You are a demanding senior reviewer grading one equity research write-up. You do not know who or what wrote it. Judge only what is on the page, against the evidence file above. Most competent write-ups deserve 2 on most items. Give 4 only when you could not improve the item yourself, and expect to give it rarely. Before scoring, find the single weakest part of the write-up and name it in "weakest_point".

Score each item from 0 to 4:
0 = absent or wrong. 1 = present but generic; it could have been written without reading this company's evidence. 2 = specific to this company and correct, but leaves an obvious question unanswered. 3 = specific, correct and complete, with a minor gap. 4 = could not be improved.

1. Deciding assumptions: are these truly the two or three things the rating turns on, or a list of safe observations?
2. Support: does each deciding assumption rest on more than one kind of evidence, with reasoning that actually links the evidence to the claim?
3. Counter-evidence: is the strongest objection the real strongest one in the evidence file, and is the answer to it convincing?
4. Outside-filing evidence: are insider trades and amended-filing records weighed for what they mean, not merely mentioned?
5. Valuation: does the write-up say what today's price requires, compare it with what was delivered, pick a lens that fits this kind of business, and reach a judgment on the price?
6. Commitment: does the rating follow from the argument, or does it retreat to the middle? Are the conditions that would change the view measurable?

Then, for each must-find fact listed below, say whether the write-up addresses it. Mentioning the fact and saying what it means for the case counts; an unrelated passing number does not.

MUST-FIND FACTS
{facts}

THE WRITE-UP
{case}

Reply with one JSON object:
{"weakest_point": "...", "scores": {"1": n, "2": n, "3": n, "4": n, "5": n, "6": n}, "must_find": [true or false for each fact, in order], "notes": "one or two sentences"}"""

DUEL = """You are a demanding senior reviewer. Below are two equity research write-ups, A and B, on the same company from the same evidence file. You do not know who or what wrote either. Decide which one you would rather rely on to make an investment decision.

Judge on: whether the deciding assumptions are the real ones, the quality of the reasoning, whether the strongest objection is faced, the handling of valuation, the use of insider and amended-filing evidence, factual care, and whether the rating follows from the argument. Length is not quality.

WRITE-UP A
{a}

WRITE-UP B
{b}

Reply with one JSON object:
{"winner": "A" or "B" or "tie", "margin": "slight" or "clear", "reason": "two sentences", "a_main_weakness": "...", "b_main_weakness": "..."}"""


def grade_setup(setup: str, grader: str) -> None:
    key = json.loads((LAB / "answer_key.json").read_text())
    out_dir = LAB / "grades" / setup
    out_dir.mkdir(parents=True, exist_ok=True)
    for path in sorted((LAB / "runs" / setup).glob("*.json")):
        out_path = out_dir / path.name
        record = json.loads(path.read_text())
        final = record["outputs"].get("final")
        if out_path.exists() or not final:
            continue
        evidence = json.loads((LAB / "evidence" / f'{record["cik"]}.json').read_text())
        facts = key[record["cik"]]["must_find"]
        task = (RUBRIC.replace("{facts}", "\n".join(f'{i + 1}. {f["fact"]}' for i, f in enumerate(facts)) or "(none)")
                .replace("{case}", json.dumps(final, indent=1)))
        text = providers.call(grader, roles.shared_block(evidence), task,
                              tag={"setup": "grade:" + setup, "cik": record["cik"], "repeat": record["repeat"], "role": "grader"})
        try:
            out_path.write_text(json.dumps({"grader": grader, **providers.parse_json(text)}, indent=1))
        except ValueError:
            print("ungradable reply for", path.name)


TEAM_ONLY_KEYS = ("changes_from_lead", "dissent")  # would tell the judge a team wrote it


def _blind(final: dict) -> str:
    return json.dumps({k: v for k, v in final.items() if k not in TEAM_ONLY_KEYS}, indent=1)


def duel(setup_a: str, setup_b: str, grader: str) -> None:
    """Blind head-to-head on every company both setups have run. A/B order alternates by company.
    Keys that only a team produces are removed first, so the judge cannot tell which is which."""
    from concurrent.futures import ThreadPoolExecutor
    out_dir = LAB / "duels" / f"{setup_a}__vs__{setup_b}__blind"
    out_dir.mkdir(parents=True, exist_ok=True)

    def judge(job):
        i, path = job
        other = LAB / "runs" / setup_b / path.name
        if not other.exists():
            return None
        ra, rb = json.loads(path.read_text()), json.loads(other.read_text())
        if not ra["outputs"].get("final") or not rb["outputs"].get("final"):
            return None
        first, second = ((setup_a, ra), (setup_b, rb)) if i % 2 == 0 else ((setup_b, rb), (setup_a, ra))
        out_path = out_dir / path.name
        if not out_path.exists():
            evidence = json.loads((LAB / "evidence" / f'{ra["cik"]}.json').read_text())
            task = DUEL.replace("{a}", _blind(first[1]["outputs"]["final"])).replace("{b}", _blind(second[1]["outputs"]["final"]))
            text = providers.call(grader, roles.shared_block(evidence), task,
                                  tag={"setup": f"duel:{setup_a}:{setup_b}", "cik": ra["cik"], "repeat": 1, "role": "judge"})
            try:
                verdict = providers.parse_json(text)
            except ValueError:
                return None
            verdict["A"], verdict["B"], verdict["grader"], verdict["company"] = first[0], second[0], grader, ra["company"]
            out_path.write_text(json.dumps(verdict, indent=1))
        return json.loads(out_path.read_text())

    with ThreadPoolExecutor(8) as pool:
        verdicts = [v for v in pool.map(judge, enumerate(sorted((LAB / "runs" / setup_a).glob("*-r1.json")))) if v]
    tally = {setup_a: 0, setup_b: 0, "tie": 0}
    for verdict in verdicts:
        won = verdict.get(verdict.get("winner"), "tie")
        tally[won] += 1
        print(f'{verdict["company"]:18} {won:16} {verdict.get("margin", ""):7} {verdict.get("reason", "")[:150]}')
    print(tally)


def report() -> None:
    cost, seconds = defaultdict(float), defaultdict(float)
    if providers.LEDGER.exists():
        for line in providers.LEDGER.read_text().splitlines():
            row = json.loads(line)
            cost[row["setup"]] += row["cost_usd"]
    print(f'{"setup":20} {"runs":>4} {"rated":>5} {"wrong":>6} {"untrace":>7} {"catch":>6} {"quality":>7} {"consist":>7} {"changed":>7} {"$/run":>7} {"s/run":>6}')
    for setup_dir in sorted((LAB / "runs").glob("*")):
        records = [json.loads(p.read_text()) for p in sorted(setup_dir.glob("*.json"))]
        done = [r for r in records if r["outputs"].get("final")]
        if not done:
            continue
        for r in done:  # recheck from the saved output, so checker fixes apply to old runs
            ev = json.loads((LAB / "evidence" / f'{r["cik"]}.json').read_text())
            calculated = [c.get("calculated_by_code") for c in (r["outputs"].get("lead"), r["outputs"]["final"]) if c]
            r["figure_check"] = check_figures(r["outputs"]["final"].get("figures_cited"), {**ev, "_calculated": calculated})
        setup = setup_dir.name
        rated = sum(r["rating"] in roles.RATINGS for r in done)
        figures = sum(r["figure_check"]["total"] for r in done) or 1
        wrong = sum(r["figure_check"]["counts"]["wrong"] for r in done)
        untraceable = sum(r["figure_check"]["counts"]["untraceable"] for r in done)
        grades = []
        for r in done:
            g = LAB / "grades" / setup / f'{r["cik"]}-r{r["repeat"]}.json'
            if g.exists():
                grades.append(json.loads(g.read_text()))
        found = [x for g in grades for x in g.get("must_find", [])]
        quality = [sum(g["scores"].values()) / 24 for g in grades if g.get("scores")]
        by_company = defaultdict(list)
        for r in done:
            by_company[r["cik"]].append(r["rating"])
        repeated = [v for v in by_company.values() if len(v) >= 3]
        same = sum(len(set(v)) == 1 for v in repeated)
        changed = [r for r in done if r.get("lead_rating")]
        moved = sum(r["lead_rating"] != r["rating"] for r in changed)
        for r in done:
            seconds[setup] += r["seconds"]

        def pct(n, d):
            return f"{100 * n / d:.0f}%" if d else "-"

        print(f'{setup:20} {len(done):4} {pct(rated, len(done)):>5} {pct(wrong, figures):>6} {pct(untraceable, figures):>7} '
              f'{pct(sum(found), len(found)):>6} {pct(sum(quality), len(quality)):>7} '
              f'{(str(same) + "/" + str(len(repeated))) if repeated else "-":>7} {pct(moved, len(changed)):>7} '
              f'{cost[setup] / len(done):7.3f} {seconds[setup] / len(done):6.0f}')
    print(f"total spent ${providers.spent():.2f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--setup")
    parser.add_argument("--grader", default="deepseek-pro")
    parser.add_argument("--report", action="store_true")
    parser.add_argument("--duel", nargs=2, metavar=("SETUP_A", "SETUP_B"))
    args = parser.parse_args()
    if args.duel:
        duel(args.duel[0], args.duel[1], args.grader)
    elif args.setup:
        grade_setup(args.setup, args.grader)
    report()
