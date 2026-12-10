"""Ported from analyst-lab/check.py (November 2026) for the backend analyst job.

Check every figure an analyst cites against the frozen evidence file.

Design: docs/design/analyst.md
"""
from __future__ import annotations

TABLES = (("annual_figures", "fiscal_year_end"), ("annual_ratios_calculated_by_code", "fiscal_year_end"),
          ("quarters", "quarter_end"))


def _all_numbers(node, out: list) -> list:
    if isinstance(node, bool):
        return out
    if isinstance(node, (int, float)):
        out.append(float(node))
    elif isinstance(node, dict):
        for value in node.values():
            _all_numbers(value, out)
    elif isinstance(node, list):
        for value in node:
            _all_numbers(value, out)
    return out


def _close(a: float, b: float) -> bool:
    return abs(a - b) <= 0.005 * max(abs(a), abs(b), 1e-9)


def check_figures(cited: list, evidence: dict) -> dict:
    """Classify each cited figure: exact, loose (value exists elsewhere in the file),
    wrong (field and period found, value differs) or untraceable."""
    pool = _all_numbers(evidence, [])
    results = []
    for item in cited or []:
        if not isinstance(item, dict):
            results.append({"item": item, "status": "untraceable"})
            continue
        field, period, value = item.get("field"), str(item.get("period")), item.get("value")
        if not isinstance(value, (int, float)) or isinstance(value, bool):
            results.append({**item, "status": "untraceable"})
            continue
        # The same date can be both a fiscal year end and a quarter end, so collect
        # every table's value for it and accept a match with any of them.
        found = [row[field] for table, period_key in TABLES for row in evidence.get(table, [])
                 if str(row.get(period_key)) == period and row.get(field) is not None]
        if found and any(_close(float(value), float(f)) for f in found):
            results.append({**item, "status": "exact"})
        elif found and not any(_close(float(value), n) for n in pool):
            results.append({**item, "status": "wrong", "expected": found})
        elif any(_close(float(value), n) for n in pool):
            results.append({**item, "status": "loose"})
        else:
            results.append({**item, "status": "untraceable"})
    counts = {s: sum(r["status"] == s for r in results) for s in ("exact", "loose", "wrong", "untraceable")}
    return {"counts": counts, "total": len(results), "problems": [r for r in results if r["status"] in ("wrong", "untraceable")]}
