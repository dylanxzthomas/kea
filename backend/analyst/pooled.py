"""One published view from several independent runs of the same analysis.

Two runs on the same evidence can set their cases differently. The published
cases are the average of the runs' case inputs, name by name, and the rating
arithmetic and the conviction checks are then applied to those averaged cases
exactly as they are to a single run. One further conviction check is added:
the runs must agree with each other.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import conviction as conviction_rules
from . import ratings

CASE_INPUTS = ("weight", "earnings_growth", "return_on_new_investment", "advantage_years")


class PoolError(ValueError):
    """The runs cannot be pooled: none given, mismatched case names, or non-positive starting earnings."""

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


def _evaluate(cases: list, earnings: float, share_price: float, required_return: float) -> dict:
    return ratings.evaluate({"earnings_basis": "reported", "cases": cases}, share_price=share_price, required_return=required_return,
                            reported_earnings_per_share=earnings, revenue_per_share=None)


def publish(runs: list, *, share_price: float, required_return: float, calibration_spread: float) -> dict:
    """The published view from several runs of the four roles on the same evidence.

    Each run is {"cases": [...], "earnings_per_share": the starting earnings its
    cases grow from, "figure_problems": how many cited figures did not trace,
    "lead": {"cases": [...], "earnings_per_share": ...} or None}.

    Returns the averaged cases and starting earnings, the full calculation on
    them (`calculated`, as `ratings.evaluate` returns it), each run's own
    implied return, whether the runs agree, and the conviction.
    """
    if not runs:
        raise PoolError("No runs to publish.")
    cases = average_cases([run["cases"] for run in runs])
    earnings = average_starting_earnings([run["earnings_per_share"] for run in runs])
    calculated = _evaluate(cases, earnings, share_price, required_return)
    single = [_evaluate([{k: c[k] for k in ("name",) + CASE_INPUTS} for c in run["cases"]], run["earnings_per_share"], share_price,
                        required_return)["implied_annual_return"] for run in runs]
    leads = [run.get("lead") for run in runs]
    lead_return = None
    if all(lead and lead.get("cases") for lead in leads):
        lead_return = _evaluate(average_cases([lead["cases"] for lead in leads]),
                                average_starting_earnings([lead["earnings_per_share"] for lead in leads]),
                                share_price, required_return)["implied_annual_return"]
    base = next((c for c in calculated["cases"] if c["name"] == "base"), calculated["cases"][0])
    agreement = runs_agree(single, calibration_spread)
    level = conviction_rules.conviction_by_implied_return(
        implied_return=calculated["implied_annual_return"], required_return=required_return, base_case_implied_return=base["implied_return"],
        cases=calculated["cases"], figure_problems=sum(run.get("figure_problems", 0) for run in runs),
        calibration_spread=calibration_spread, lead_implied_return=lead_return)
    return {"runs": len(runs), "cases": cases, "earnings_per_share": round(earnings, 6), "calculated": calculated,
            "implied_annual_return": calculated["implied_annual_return"], "single_run_implied_returns": single,
            "runs_agree": agreement, "conviction": with_agreement(level, agreement)}
