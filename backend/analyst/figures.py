"""Check every figure a write-up cites against the evidence it was given.

Design: docs/design/analyst.md
"""
from __future__ import annotations

TOLERANCE = 0.005


def _numbers(node, out: list) -> list:
    if isinstance(node, bool):
        return out
    if isinstance(node, (int, float)):
        out.append(float(node))
    elif isinstance(node, dict):
        for value in node.values():
            _numbers(value, out)
    elif isinstance(node, list):
        for value in node:
            _numbers(value, out)
    return out


def _close(a: float, b: float) -> bool:
    return abs(a - b) <= TOLERANCE * max(abs(a), abs(b), 1e-9)


def check_figures(cited: list, evidence: dict, tables: tuple[tuple[str, str], ...]) -> dict:
    """Classify each cited figure.

    `cited` holds {"field", "period", "value"} items. `tables` names the
    evidence tables and their period key, for example
    (("annual_figures", "fiscal_year_end"), ("quarters", "quarter_end")).

    exact: the field and period were found and the value matches.
    loose: not found by field and period, but the value appears in the evidence.
    wrong: the field and period were found and the value matches nothing.
    untraceable: the value appears nowhere in the evidence.
    """
    pool = _numbers(evidence, [])
    results = []
    for item in cited or []:
        value = item.get("value") if isinstance(item, dict) else None
        if not isinstance(value, (int, float)) or isinstance(value, bool):
            results.append({"item": item, "status": "untraceable"})
            continue
        field, period = item.get("field"), str(item.get("period"))
        # One date can be both a year end and a quarter end, so collect every table's value for it.
        found = [row[field] for table, key in tables for row in evidence.get(table, [])
                 if str(row.get(key)) == period and row.get(field) is not None]
        in_pool = any(_close(float(value), n) for n in pool)
        if found and any(_close(float(value), float(f)) for f in found):
            status = "exact"
        elif found and not in_pool:
            status = "wrong"
        elif in_pool:
            status = "loose"
        else:
            status = "untraceable"
        results.append({**item, "status": status, **({"expected": found} if status == "wrong" else {})})
    counts = {s: sum(r["status"] == s for r in results) for s in ("exact", "loose", "wrong", "untraceable")}
    return {"counts": counts, "total": len(results),
            "problems": [r for r in results if r["status"] in ("wrong", "untraceable")]}
