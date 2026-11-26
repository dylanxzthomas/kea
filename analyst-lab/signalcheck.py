"""Which plain signals related to the next year's change in market value?

Figures only, no model calls. Specified in OVERNIGHT.md before it was run.
"""
from __future__ import annotations

import json
import statistics
from pathlib import Path

import conviction
import historycheck
import model

LAB = Path(__file__).resolve().parent


def main() -> None:
    history = json.loads((LAB / "multiples_history.json").read_text())
    windows = {k: {} for k in (5, 4, 3, 2)}      # start column index -> signal -> {company: value}
    outcome = {k: {} for k in windows}
    for name in ("companies.json", "companies-holdout.json"):
        for c in json.loads((LAB / name).read_text())["companies"]:
            ev = json.loads((LAB / "evidence" / f'{c["cik"]}.json').read_text())
            record = history.get(ev["company"].get("ticker") or "")
            annual, ratios = ev["annual_figures"], ev["annual_ratios_calculated_by_code"]
            if not record or len(annual) < 8:
                continue
            ps = record["ps"]

            def value(k):
                return ps[k] * annual[-k]["revenue"] if k < len(ps) and ps[k] and annual[-k]["revenue"] else None

            for k in windows:
                start, end = value(k), value(k - 1)
                if not start or not end:
                    continue
                row, ratio, prev_ratio = annual[-k], ratios[-k], ratios[-k - 1]
                signals = {
                    "1 earnings yield": row["net_income"] / start if row["net_income"] is not None else None,
                    "2 sales yield": 1 / ps[k],
                    "3 return on equity": ratio["return_on_equity"],
                    "4 operating margin": ratio["operating_margin"],
                    "5 revenue growth": ratio["revenue_growth"],
                    "6 momentum": (start / value(k + 1) - 1) if value(k + 1) else None,
                    "7 change in operating margin": ratio["operating_margin"] - prev_ratio["operating_margin"]
                    if ratio["operating_margin"] is not None and prev_ratio["operating_margin"] is not None else None,
                }
                past, past_ratios = annual[:len(annual) - k + 1], ratios[:len(ratios) - k + 1]
                before = past[-4]["revenue"] if len(past) >= 4 else None
                trailing = (row["revenue"] / before) ** (1 / 3) - 1 if before and before > 0 else 0.04
                growth = min(max(0.5 * trailing + 0.02, 0.0), 0.25)
                roes = [r["return_on_equity"] for r in past_ratios[-3:] if r["return_on_equity"] is not None]
                roi = min(max(statistics.median(roes), 0.08), 0.50) if roes else 0.12
                margins = [r["net_margin"] for r in past_ratios[-3:] if r["net_margin"] is not None]
                earnings = row["net_income"] if row["net_income"] and row["net_income"] > 0 \
                    else row["revenue"] * max(statistics.median(margins) if margins else 0.05, 0.05)
                k_required = historycheck.MARKET_RETURN + historycheck._premium(past, past_ratios)
                signals["8 value model gap"] = model.three_year_return(start / earnings, growth, roi, 10, k_required)["annual_return"] - k_required
                outcome[k][c["name"]] = end / start - 1
                for label, v in signals.items():
                    if v is not None:
                        windows[k].setdefault(label, {})[c["name"]] = v
    labels = sorted({label for w in windows.values() for label in w})
    table = {}
    print(f'{"signal":30} ' + " ".join(f"window{i + 1:>2}" for i in range(4)) + "   average  positive  companies")
    for label in labels:
        values = []
        for k in (5, 4, 3, 2):
            scores = windows[k].get(label)
            values.append(conviction.spearman(scores, outcome[k]) if scores and len(scores) >= 15 else None)
        present = [v for v in values if v is not None]
        table[label] = {"per_window": values, "average": round(statistics.mean(present), 3), "positive_windows": sum(v > 0 for v in present),
                        "windows": len(present), "companies": [len(windows[k].get(label, {})) for k in (5, 4, 3, 2)]}
        print(f"{label:30} " + " ".join(f"{v:+8.2f}" if v is not None else "       -" for v in values)
              + f'   {table[label]["average"]:+.3f}   {table[label]["positive_windows"]} of {len(present)}   {table[label]["companies"]}')
    med = [round(statistics.median(outcome[k].values()), 3) for k in (5, 4, 3, 2)]
    print("median one-year change in each window:", med)
    (LAB / "signal-check.json").write_text(json.dumps({"signals": table, "median_change_by_window": med}, indent=1))


if __name__ == "__main__":
    main()
