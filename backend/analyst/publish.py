"""Shape researched memo runs into the published view the app reads.

Ported from analyst-lab/memo_export.py (contract), analyst-lab/convictioncheck.py
(calibration spread) and analyst-lab/poolscore.py (pooling), November 2026, so the
server never imports the lab at runtime. A published view is the average of two
runs of the four roles on the same evidence (backend/analyst/pooled.py). Every
return and price is calculated here from the stated cases; prose comes from the
single run whose own implied return sits closest to the averaged one.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from . import conviction as conviction_rules
from . import pooled, risk, value_model

# The U.S. market conventions the required return is set from (analyst-lab/key.py MARKET).
MARKET = {"multiple": 25.4, "growth": 0.06, "return_on_new_investment": 0.18, "advantage_years": 20}

KIND = {"annual-report": "Annual report", "quarterly-report": "Quarterly report",
        "results-release": "Results release", "earnings-call": "Earnings call",
        "prior-annual-report": "Last year's annual report", "proxy-statement": "Proxy statement",
        "current-reports": "8-K reports since the last periodic report", "earlier-earnings-call": "Earlier earnings call",
        "competitor-results": "Competitor results release"}
CASE_INPUTS = ("name",) + pooled.CASE_INPUTS


def calibration_spread() -> float:
    """How far the required return moves between two reasonable market calibrations."""
    return round(risk.market_required_return(MARKET["multiple"], advantage_years=20)
                 - risk.market_required_return(MARKET["multiple"], advantage_years=10), 4)


def kind_of(doc: dict) -> str:
    """Reader-facing name for a source document kind; competitor releases name the competitor."""
    if doc.get("about"):
        return f'{doc["about"].title()} results release (competitor)'
    return KIND.get(doc.get("kind"), str(doc.get("kind", "Document")).replace("-", " ").capitalize())


def _ids(node) -> list:
    out = []
    if isinstance(node, dict):
        for key, value in node.items():
            out += [str(v) for v in value] if key == "citations" and isinstance(value, list) else _ids(value)
    elif isinstance(node, list):
        for value in node:
            out += _ids(value)
    return out


def ranking(baseline: dict, current: dict) -> dict:
    """Label, rank and set size for every company, by implied return minus required return.

    `baseline` maps company name to its stored gap (the lab's sixty-company
    sensitivity set); `current` adds or replaces gaps from published memos."""
    rows = dict(baseline)
    rows.update(current)
    labels = conviction_rules.relative_labels(rows)
    order = sorted(rows, key=lambda name: -rows[name])
    return {name: {"label": labels[name], "rank": order.index(name) + 1, "ranked_among": len(order)} for name in rows}


def _inputs(calc: dict) -> list:
    return [{k: c[k] for k in CASE_INPUTS} for c in calc["cases"]]


def pool_runs(records: list) -> dict:
    """The published calculation from two or more run records, by the backend rule."""
    first = records[0]
    runs = []
    for r in records:
        lead = (r.get("lead") or {}).get("calculated_by_code")
        runs.append({"cases": _inputs(r["calculated"]), "earnings_per_share": r["calculated"]["earnings_per_share_used"],
                     "figure_problems": len(r["checks"]["2_figures"]["problems"]),
                     "lead": {"cases": _inputs(lead), "earnings_per_share": lead["earnings_per_share_used"]}
                     if lead and lead.get("cases") else None})
    return pooled.publish(runs, share_price=first["share_price"]["usd"], required_return=first["calculated"]["required_return"],
                          calibration_spread=calibration_spread())


def gap(pool: dict) -> float:
    """Implied annual return minus required return, the number the desk ranks on."""
    return round(pool["implied_annual_return"] - pool["calculated"]["required_return"], 4)


def _series(history: dict, name: str) -> list:
    reported = ((history.get("drivers") or {}).get(name) or {}).get("reported_by_quarter") or {}
    return [{"quarter_end": q, "value": v} for q, v in sorted(reported.items())][-12:]


def _drivers(record: dict) -> list:
    steps = record.get("driver_steps") or {}
    mapped = {d.get("name"): d for d in ((steps.get("map") or {}).get("drivers") or [])}
    out = []
    for d in (record["final"]["memo"].get("drivers") or []):
        name = d.get("name")
        measure = (mapped.get(name) or {}).get("measure") or {}
        reading = d.get("current_reading") or {}
        out.append({"name": name, "why": d.get("why_it_matters"), "measure": measure.get("what"), "unit": measure.get("unit"),
                    "latest": reading.get("summary"), "direction": reading.get("direction"),
                    "what_the_price_assumes": d.get("what_the_price_assumes"), "what_history_shows": d.get("what_history_shows"),
                    "unknowable": bool(d.get("unknowable")), "citations": reading.get("citations") or [],
                    "history": _series(steps.get("history") or {}, name)})
    return out


def headline(company: str, label: str, conviction: str, implied, required: float) -> str:
    """One plain sentence for the top of the analysis."""
    if implied is None:
        return f"Kea rates {company} {label} with {conviction} conviction."
    edge = implied - required
    word = "more than" if edge > 0.0005 else "less than" if edge < -0.0005 else "about"
    return (f"Kea rates {company} {label} with {conviction} conviction: at today's price the business offers about "
            f"{implied * 100:.1f}% a year, {word} the {required * 100:.1f}% it should earn for its risk.")


def contract(rep: dict, pool: dict, place: dict, *, runs: int) -> dict:
    """The app's memo object: the representative run's prose on the averaged calculation."""
    final, memo = rep["final"], rep["final"]["memo"]
    calc = pool["calculated"]
    offers = calc["price_that_offers"]
    price = rep["share_price"]["usd"]
    multiple = price / pool["earnings_per_share"]
    stated = {c["name"]: c for c in (final.get("scenarios") or {}).get("cases") or []}
    docs = {d["doc_id"]: d for d in rep.get("documents") or []}
    drivers = _drivers(rep)
    cited = list(dict.fromkeys(_ids(memo) + _ids(final.get("scenarios") or {}) + [c for d in drivers for c in d["citations"]]))
    sources = []
    notes, news = (rep.get("sources") or {}).get("notes") or {}, (rep.get("sources") or {}).get("news") or {}
    for cid in cited:
        if cid in notes:
            note = notes[cid]
            doc = docs.get(note.get("doc"), {})
            sources.append({"id": cid, "kind": "document", "document": kind_of(doc), "period": doc.get("period"),
                            "filed": doc.get("filed"), "quote": note.get("quote")})
        elif cid in news:
            item = news[cid]
            sources.append({"id": cid, "kind": "news", "claim": item.get("claim"), "corroboration": item.get("corroboration"),
                            "urls": item.get("urls") or []})
    level = pool["conviction"]
    agree = pool["runs_agree"]
    cases = []
    for c in calc["cases"]:
        build = (stated.get(c["name"]) or {}).get("build") or {}
        cases.append({"name": c["name"], "weight": c["weight"], "earnings_growth": c["earnings_growth"],
                      "return_on_new_investment": c["return_on_new_investment"], "advantage_years": c["advantage_years"],
                      "implied_return": value_model.implied_return(multiple, [(1, c["earnings_growth"], c["return_on_new_investment"], c["advantage_years"])]),
                      "revenue": build.get("revenue"), "margin": build.get("margin"), "share_count": build.get("share_count"),
                      "arithmetic": build.get("how_this_gives_the_earnings_growth"),
                      "citations": (stated.get(c["name"]) or {}).get("citations") or []})
    versus = memo.get("versus_consensus") or {}
    competitors = memo.get("competitors") or {}
    checks = rep.get("checks") or {}
    implied = pool["implied_annual_return"]
    required = calc["required_return"]
    disagreement = None
    if not agree["agree"]:
        disagreement = (f"Two separate runs on the same evidence landed {agree['largest_difference'] * 100:.1f} points apart, "
                        f"more than the {calibration_spread() * 100:.1f}-point spread Kea treats as noise, so conviction stays low.")
    return {
        "ticker": rep["ticker"], "company": rep["company"], "cik": rep.get("cik"), "written_on": rep["written_on"],
        "share_price": price, "price_date": rep["share_price"]["close_date"],
        "label": place["label"], "rank": place["rank"], "ranked_among": place["ranked_among"],
        "conviction": level["level"], "conviction_failed_checks": level["failed"],
        "implied_annual_return": implied, "required_return": required,
        "buy_below": offers["required_return_plus_two_points"], "priced_about_right_at": offers["required_return"],
        "avoid_above": offers["required_return_minus_two_points"],
        "target_prices": [{"target": float(t), "price": p} for t, p in sorted(offers["investor_targets"].items(), key=lambda kv: float(kv[0]))],
        "holding_periods": [{"years": int(k), "expected_annual_return": v["expected_annual_return"]}
                            for k, v in sorted(calc["by_holding_years"].items(), key=lambda kv: int(kv[0]))],
        "earnings_basis": rep["calculated"].get("earnings_basis", "reported"), "earnings_per_share_used": pool["earnings_per_share"],
        "what_the_price_assumes": memo.get("what_the_price_assumes", ""),
        "reasons": [{"text": r.get("reason", ""), "citations": r.get("citations") or []} for r in memo.get("reasons") or []],
        "risks": [{"text": r.get("risk", ""), "citations": r.get("citations") or []} for r in memo.get("risks") or []],
        "change_conditions": [{"condition": c.get("condition", ""), "measure": c.get("measure", ""), "threshold": c.get("threshold", ""),
                               "check_by": c.get("check_by", ""), "reported_in": c.get("where_it_will_be_reported")}
                              for c in memo.get("change_conditions") or []],
        "cases": cases,
        "competitors": {"text": competitors.get("summary", ""), "citations": competitors.get("citations") or []},
        "consensus": {"view": versus.get("consensus_view"), "differs": bool(versus.get("differs")), "how": versus.get("how", ""),
                      "citations": versus.get("citations") or []},
        "single_source_claims": memo.get("single_source_claims") or [],
        "sources": sources,
        "documents_read": [{"kind": kind_of(d), "period": d.get("period"), "filed": d.get("filed"), "notes": d.get("notes_kept", 0)}
                           for d in rep.get("documents") or []],
        "checks": {"quotes_checked": (checks.get("1_quotes") or {}).get("checked", 0),
                   "figures_checked": (checks.get("2_figures") or {}).get("total", 0),
                   "citations": (checks.get("3_sources") or {}).get("citations", 0)},
        "summary": headline(rep["company"], place["label"], level["level"], implied, required),
        "thesis": final.get("summary"),
        "business": ((rep.get("driver_steps") or {}).get("map") or {}).get("business_in_one_line"),
        "drivers": drivers,
        "runs_averaged": runs, "runs_agree": agree["agree"], "runs_disagreement": disagreement,
        "single_run_implied_returns": pool["single_run_implied_returns"],
    }


def representative(records: list, pool: dict) -> dict:
    """The run whose own implied return is closest to the pooled one; its prose is published.
    A run without an implied return is treated as 9 (900%) so it is never picked over one with a value."""
    target = pool["implied_annual_return"]
    singles = pool["single_run_implied_returns"]
    best = min(range(len(records)), key=lambda i: abs((singles[i] if singles[i] is not None else 9) - (target or 0)))
    return records[best]


def published_view(records: list, place: dict) -> dict:
    """Pool the run records and shape the published memo from the representative run and `place` (label, rank)."""
    pool = pool_runs(records)
    return contract(representative(records, pool), pool, place, runs=len(records))
