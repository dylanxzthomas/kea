"""Labels from rank, and conviction by rule.

Where the Buy and Avoid lines fall on an absolute scale depends on a market
calibration nobody can defend to the decimal. The order of companies barely
moves with it. So the label comes from a company's rank among all companies
rated together, and conviction comes from fixed checks, never from how sure
the prose sounds.

Design: docs/design/analyst.md
"""
from __future__ import annotations

LABELS = ("Strong Avoid", "Avoid", "Hold", "Buy", "Strong Buy")
# Share of the rated set given each label, worst first.
QUOTAS = (0.10, 0.20, 0.40, 0.20, 0.10)


def relative_labels(gaps: dict) -> dict:
    """Label each company by where its expected-minus-required return ranks in the set."""
    ordered = sorted(gaps, key=lambda key: gaps[key])
    n = len(ordered)
    cut, total = [], 0.0
    for quota in QUOTAS:
        total += quota
        cut.append(round(total * n))
    labels, band = {}, 0
    for position, key in enumerate(ordered):
        while band < len(cut) - 1 and position >= cut[band]:
            band += 1
        labels[key] = LABELS[band]
    return labels


def spearman(a: dict, b: dict) -> float:
    """Rank correlation between two scorings of the same companies."""
    keys = [k for k in a if k in b]
    if len(keys) < 2:
        return 1.0

    def ranks(values: dict) -> dict:
        order = sorted(keys, key=lambda k: values[k])
        return {k: i for i, k in enumerate(order)}

    ra, rb = ranks(a), ranks(b)
    n = len(keys)
    return round(1 - 6 * sum((ra[k] - rb[k]) ** 2 for k in keys) / (n * (n * n - 1)), 3)


def fragile(cases: list) -> bool:
    """True when any case has growth outrunning the return on new investment.
    Such a business needs outside money to grow and its value swings on small changes."""
    return any(c["earnings_growth"] > c["return_on_new_investment"] for c in cases)


def conviction(*, labels_by_calibration: list, cases: list, expected_minus_required: float,
               figure_problems: int, lead_label: str | None = None, label: str | None = None) -> dict:
    """High, medium or low, from fixed checks. Returns the level and every check's result.

    Each case needs earnings_growth, return_on_new_investment and
    annual_return_minus_required. `lead_label` and `label` are the lead
    analyst's and the chair's ratings when a team produced the analysis.
    """
    base = next((c for c in cases if c.get("name") == "base"), cases[0])
    checks = {
        "same label under every market calibration": len(set(labels_by_calibration)) == 1,
        "growth is funded by the business's own returns": not fragile(cases),
        "the base case alone points the same way as the weighted result":
            abs(expected_minus_required) < 0.02 or (base["annual_return_minus_required"] > 0) == (expected_minus_required > 0),
        "every cited figure traced to the evidence": figure_problems == 0,
    }
    if lead_label is not None and label is not None:
        checks["survived the challengers within one step"] = abs(LABELS.index(lead_label) - LABELS.index(label)) <= 1
    failed = [name for name, ok in checks.items() if not ok]
    level = "high" if not failed else "medium" if len(failed) == 1 and checks["growth is funded by the business's own returns"] else "low"
    return {"level": level, "failed": failed, "checks": checks}


def conviction_by_implied_return(*, implied_return: float, required_return: float, base_case_implied_return: float | None,
                                 cases: list, figure_problems: int, calibration_spread: float,
                                 lead_implied_return: float | None = None) -> dict:
    """High, medium or low, from fixed checks on the implied return.

    This replaces `conviction` for new ratings. That function asked whether a
    fixed-threshold label held under three market calibrations, but the label
    a reader sees now comes from rank, which a calibration cannot move.

    `calibration_spread` is how far the market's required return moves between
    the calibrations in use (the market's multiple read as paying for 10 years
    of advantage against 20). It is the one yardstick for "close": a view that
    sits within it of the required return, or that the challengers moved by
    more than it, is not a firm view.
    """
    gap = implied_return - required_return
    checks = {
        "the view is the same under every market calibration": abs(gap) > calibration_spread,
        "growth is funded by the business's own returns": not fragile(cases),
        "the base case alone points the same way as the weighted result":
            base_case_implied_return is not None and (base_case_implied_return > required_return) == (gap > 0),
        "every cited figure traced to the evidence": figure_problems == 0,
    }
    if lead_implied_return is not None:
        checks["the challengers moved the implied return by less than the calibration spread"] = (
            abs(implied_return - lead_implied_return) <= calibration_spread)
    failed = [name for name, ok in checks.items() if not ok]
    level = "high" if not failed else "medium" if len(failed) == 1 and checks["growth is funded by the business's own returns"] else "low"
    return {"level": level, "failed": failed, "checks": checks}
