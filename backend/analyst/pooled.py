"""One published view from several independent runs of the same analysis.

Two runs on the same evidence can set their cases differently. The published
cases are the average of the runs' case inputs, name by name, and the rating
arithmetic and the conviction checks are then applied to those averaged cases
exactly as they are to a single run. One further conviction check is added:
the runs must agree with each other.
"""
from __future__ import annotations

CASE_INPUTS = ("weight", "earnings_growth", "return_on_new_investment", "advantage_years")


class PoolError(ValueError):
    pass


def _mean(values: list) -> float:
    return sum(values) / len(values)


def average_cases(runs: list) -> list:
    """Average each case input across runs. Every run must have the same case names."""
    if not runs:
        raise PoolError("No runs to average.")
    names = [c["name"] for c in runs[0]]
    for cases in runs[1:]:
        if sorted(c["name"] for c in cases) != sorted(names):
            raise PoolError("The runs do not have the same cases.")
    out = []
    for name in names:
        same = [next(c for c in cases if c["name"] == name) for cases in runs]
        out.append({"name": name, **{k: round(_mean([c[k] for c in same]), 6) for k in CASE_INPUTS}})
    total = sum(c["weight"] for c in out)
    for c in out:
        c["weight"] = round(c["weight"] / total, 6)
    return out


def average_starting_earnings(earnings_per_share: list) -> float:
    """The starting earnings a share the averaged cases grow from."""
    if not earnings_per_share or any(e is None or e <= 0 for e in earnings_per_share):
        raise PoolError("Every run needs positive starting earnings a share.")
    return _mean(earnings_per_share)


def runs_agree(implied_returns: list, calibration_spread: float) -> dict:
    """Whether the separate runs' implied returns sit within the calibration spread of each other."""
    gap = max(implied_returns) - min(implied_returns)
    return {"largest_difference": round(gap, 4), "agree": gap <= calibration_spread}


def with_agreement(conviction: dict, agreement: dict) -> dict:
    """Add the runs-agree check to a conviction result and set the level by the usual rule."""
    checks = {**conviction["checks"], "separate runs of the analysis agree within the calibration spread": agreement["agree"]}
    failed = [name for name, ok in checks.items() if not ok]
    level = "high" if not failed else "medium" if len(failed) == 1 and checks["growth is funded by the business's own returns"] else "low"
    return {"level": level, "failed": failed, "checks": checks}
