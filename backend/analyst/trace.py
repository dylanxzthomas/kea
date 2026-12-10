"""How a call was reached: one JSON trace per analysis, for the developer.

A trace collects what the pipeline already computes and the published memo drops:
every model step with its cost and time (from the cost ledger), the driver map and
each driver's history test, each run's role outputs (lead, forensic checker,
opposing analyst, chair), the calculation from cases to rating and conviction, every
code check and what it dropped, and the news gathering counts.

Built three ways, all without a model call:
- `from_records` at the end of a live job (records are the per-run dicts run.py builds),
- the same function at export time from the lab's stored runs (scripts/export_analyst_published.py),
- `from_published` for a memo published before traces existed, from the memo, the job's
  cached work files and the ledger; role outputs are then marked as not recorded.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import json
from pathlib import Path

from . import ratings

SCHEMA = "analyst-trace-v1"
TEXT_LIMIT = 6000
NOT_RECORDED = "Not recorded for this run: role outputs were kept only from December 3, 2026."
ROLES = (("lead", "Lead analyst"), ("forensic", "Forensic checker"), ("skeptic", "Opposing analyst"), ("chair", "Chair"))
ROLE_TITLE = dict(ROLES)
STEP_TITLES = {
    "read": "Read documents into notes", "news": "News search", "driver-map": "Map the value drivers",
    "driver-history": "Driver history from results releases", "driver-research": "Research each driver",
    "blind-spots": "Blind spots", "latest": "Bring figures up to the latest quarter",
}


# What a reader needs first from a role's output; the calculation and cited figures are shown elsewhere in the trace.
PRIORITY = ("summary", "rating", "changes_from_lead", "dissent", "challenges", "deciding_assumptions", "scenarios", "edge",
            "valuation", "would_change_view", "data_gaps", "method_choices", "outside_filing_evidence_used", "memo")
OMIT = ("calculated_by_code", "figures_cited")


def _text(obj) -> str | None:
    if obj is None:
        return None
    if isinstance(obj, dict):
        ordered = {k: obj[k] for k in PRIORITY if k in obj}
        ordered.update({k: v for k, v in obj.items() if k not in ordered and k not in OMIT})
        obj = ordered
    text = obj if isinstance(obj, str) else json.dumps(obj, indent=1, ensure_ascii=False)
    return text if len(text) <= TEXT_LIMIT else text[:TEXT_LIMIT - 40] + "\n... (cut at 6,000 characters)"


def _short(text, limit: int = 400):
    if not isinstance(text, str) or not text.strip():
        return None
    text = " ".join(text.split())
    return text if len(text) <= limit else text[:limit - 1].rstrip() + "…"


def implied_return(calc) -> float | None:
    """The implied annual return of one role's stated cases, recomputed by code (as run.py does)."""
    try:
        cases = [{k: c[k] for k in ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years")} for c in calc["cases"]]
        out = ratings.evaluate({"earnings_basis": "reported", "cases": cases}, share_price=calc["multiple_of_those_earnings_today"],
                               required_return=calc["required_return"], reported_earnings_per_share=1.0, revenue_per_share=None)
        return out["implied_annual_return"]
    except (KeyError, TypeError, ValueError, ZeroDivisionError, ratings.CaseError):
        return None


# ---- steps ---------------------------------------------------------------------------

def ledger_rows(ledger, *, cik: str, setup: str | None = None, since: str | None = None) -> list:
    """Ledger rows for one company's job. `since` (ISO time) separates two jobs on the same day."""
    if not ledger:
        return []
    try:
        lines = Path(ledger).read_text().splitlines()
    except OSError:
        return []
    rows = []
    for line in lines:
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if not isinstance(row, dict) or row.get("cik") != cik:
            continue
        if setup is not None and row.get("setup") != setup:
            continue
        if since is not None and str(row.get("at", "")) < since:
            continue
        rows.append(row)
    return rows


def _step_name(role: str, variants) -> str | None:
    head, _, tail = role.partition(":")
    if head in ("lead", "forensic", "skeptic", "chair"):
        if variants is not None and tail not in variants:
            return None
        return f"{ROLE_TITLE[head]} (run {tail})" if tail else ROLE_TITLE[head]
    if head == "judge":
        return None  # lab grading, not part of the analysis
    if head == "news" and tail.startswith("fanout"):
        return "News fan-out: " + tail.removeprefix("fanout-").replace("-", " ")
    return STEP_TITLES.get(head, head.replace("-", " ").capitalize())


def steps(rows: list, *, variants=None) -> list:
    """One entry per step in the order steps first ran: model, model seconds, cost and call counts."""
    out, index = [], {}
    for row in rows:
        name = _step_name(str(row.get("role") or "call"), variants)
        if name is None:
            continue
        if name not in index:
            index[name] = len(out)
            out.append({"name": name, "models": [], "seconds": 0.0, "cost_usd": 0.0, "calls": 0, "input_tokens": 0, "output_tokens": 0})
        step = out[index[name]]
        model = row.get("model")
        if model and model not in step["models"]:
            step["models"].append(model)
        step["seconds"] += float(row.get("seconds") or 0)
        step["cost_usd"] += float(row.get("cost_usd") or 0)
        step["calls"] += 1
        step["input_tokens"] += int(row.get("input_tokens") or 0)
        step["output_tokens"] += int(row.get("output_tokens") or 0)
    return [{"name": s["name"], "model": ", ".join(s["models"]) or None, "seconds": round(s["seconds"], 1), "cost_usd": round(s["cost_usd"], 4),
             "detail": f'{s["calls"]} call{"s" if s["calls"] != 1 else ""}, {s["input_tokens"]:,} tokens in, {s["output_tokens"]:,} out '
                       "(seconds are model time; parallel calls overlap)"} for s in out]


# ---- drivers ---------------------------------------------------------------------------

def _history_summary(entry: dict) -> tuple[str | None, str | None]:
    if not isinstance(entry, dict):
        return (entry if isinstance(entry, str) else None), None
    moved = entry.get("moved_with_results") or {}
    parts = [f'{entry.get("quarters_found", 0)} quarters with a verified reading']
    for key, label in (("strongest_in_levels", "levels"), ("strongest_in_changes", "changes")):
        best = moved.get(key) or {}
        if best.get("result") is not None and best.get("correlation") is not None:
            parts.append(f'strongest in {label}: {str(best["result"]).replace("_", " ")} ({best.get("when", "")}), '
                         f'correlation {best["correlation"]:.2f} over {best.get("quarters_compared", "?")} quarters')
    return "; ".join(parts), moved.get("verdict")


def drivers(record: dict | None, memo: dict | None) -> list:
    """Each value driver with its measure and history-test summary: from the run's driver map when
    recorded, else from the published memo's drivers."""
    steps_ = (record or {}).get("driver_steps") or {}
    mapped = ((steps_.get("map") or {}).get("drivers")) or []
    history = ((steps_.get("history") or {}).get("drivers")) or {}
    out = []
    if mapped:
        for d in mapped:
            name = d.get("name")
            measure = d.get("measure") if isinstance(d.get("measure"), dict) else {}
            test, verdict = _history_summary(history.get(name))
            text = measure.get("what") if measure else (d.get("measure") if isinstance(d.get("measure"), str) else None)
            out.append({"name": name, "measure": text,
                        "history_test": test or "Not in the quarterly results release, so it has no verified history.", "verdict": verdict})
        return out
    for d in (memo or {}).get("drivers") or []:
        series = d.get("history") or []
        out.append({"name": d.get("name"), "measure": d.get("measure"),
                    "history_test": f"{len(series)} quarters with a verified reading" if series else "No verified history.",
                    "verdict": d.get("what_history_shows")})
    return out


# ---- roles -----------------------------------------------------------------------------

def _challenge_summary(output: dict) -> str | None:
    items = [c for c in (output or {}).get("challenges") or [] if isinstance(c, dict)]
    if not items:
        return None
    first = items[0].get("challenge") or items[0].get("target_claim")
    return _short(f"{len(items)} challenge{'s' if len(items) != 1 else ''}. First: {first}")


def roles(record: dict) -> list:
    """Lead, forensic, skeptic and chair outputs present in one run record, each with a short summary,
    its rating, implied return and the (length-limited) full text."""
    lead, final = record.get("lead") or {}, record.get("final") or {}
    challenges = record.get("challenges") or {}
    out = []
    if lead:
        calc = lead.get("calculated_by_code") or {}
        out.append({"role": ROLE_TITLE["lead"], "summary": _short(lead.get("summary")), "label": calc.get("rating") or lead.get("rating"),
                    "implied_return": implied_return(calc), "text": _text(lead)})
    for key in ("forensic", "skeptic"):
        if challenges.get(key):
            out.append({"role": ROLE_TITLE[key], "summary": _challenge_summary(challenges[key]), "label": None, "implied_return": None,
                        "text": _text(challenges[key])})
    if final:
        calc = final.get("calculated_by_code") or record.get("calculated") or {}
        changes = final.get("changes_from_lead")
        summary = _short(final.get("summary"))
        if isinstance(changes, list) and changes:
            summary = _short(f"{len(changes)} change{'s' if len(changes) != 1 else ''} from the lead. {final.get('summary') or ''}")
        out.append({"role": ROLE_TITLE["chair"], "summary": summary, "label": calc.get("rating") or final.get("rating"),
                    "implied_return": implied_return(calc), "text": _text(final)})
    return out


# ---- calculation and checks -------------------------------------------------------------

def calculation(pool: dict | None, memo: dict | None) -> dict:
    """Cases, implied and required return, gap, rank, label and conviction checks: from the pooled
    result when given, else from the memo (where only failed checks are known, all marked failed)."""
    memo = memo or {}
    if pool:
        calc = pool["calculated"]
        required = calc["required_return"]
        conviction = pool.get("conviction") or {}
        checks = [{"check": name, "passed": bool(passed)} for name, passed in (conviction.get("checks") or {}).items()]
        cases = [{k: c.get(k) for k in ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years", "implied_return")}
                 for c in calc.get("cases") or []]
        implied = pool.get("implied_annual_return")
        level = conviction.get("level")
    else:
        required = memo.get("required_return")
        cases = [{k: c.get(k) for k in ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years", "implied_return")}
                 for c in memo.get("cases") or []]
        implied = memo.get("implied_annual_return")
        level = memo.get("conviction")
        checks = [{"check": name, "passed": False} for name in memo.get("conviction_failed_checks") or []]
    gap = None if implied is None or required is None else round(implied - required, 4)
    return {"cases": cases, "weighted_implied_return": implied, "required_return": required, "gap": gap,
            "rank": memo.get("rank"), "ranked_among": memo.get("ranked_among"), "label": memo.get("label"),
            "conviction": level, "conviction_checks": checks}


def check_summary(records: list, memo: dict | None, *, extra_dropped=()) -> dict:
    """Totals of quotes, figures and citations checked across runs, plus every dropped item and why
    (deduplicated, at most 300). Without records, totals come from the memo's checks."""
    dropped = list(extra_dropped)
    quotes = figures = citations = 0
    for r in records:
        tag = f'run {r.get("variant", "?")}: '
        c = r.get("checks") or {}
        q, f, s = c.get("1_quotes") or {}, c.get("2_figures") or {}, c.get("3_sources") or {}
        quotes += int(q.get("checked") or 0)
        figures += int(f.get("total") or 0)
        citations += int(s.get("citations") or 0)
        for miss in q.get("not_found") or []:
            dropped.append({"what": tag + "quote " + (_short(miss.get("quote"), 160) or ""), "why": "not found word for word in its document"})
        for problem in f.get("problems") or []:
            what = problem if isinstance(problem, str) else json.dumps(problem, ensure_ascii=False)
            dropped.append({"what": tag + "figure " + (_short(what, 200) or ""), "why": "did not match the evidence"})
        for unknown in s.get("unknown_ids") or []:
            dropped.append({"what": tag + f"citation {unknown}", "why": "cites a source the run never read or searched"})
        for ids in s.get("single_source_claims_not_declared") or []:
            dropped.append({"what": tag + "claim citing " + ", ".join(map(str, ids)), "why": "single-source news not declared as single source"})
        for part in ("4_structure", "5_drivers"):
            for name, passed in (c.get(part) or {}).items():
                if name not in ("pass", "detail") and passed is False:
                    dropped.append({"what": tag + name, "why": "structure check failed"})
        steps_ = r.get("driver_steps") or {}
        for item in (steps_.get("research") or []) if isinstance(steps_.get("research"), list) else []:
            if isinstance(item, dict) and item.get("sources_dropped"):
                dropped.append({"what": tag + f'{item["sources_dropped"]} source(s) for driver "{item.get("driver")}"',
                                "why": "cited by the model but never returned by the search"})
    if not records and memo:
        c = memo.get("checks") or {}
        quotes, figures, citations = c.get("quotes_checked", 0), c.get("figures_checked", 0), c.get("citations", 0)
    seen, unique = set(), []
    for item in dropped:
        key = (item["what"], item["why"])
        if key not in seen:
            seen.add(key)
            unique.append(item)
    return {"quotes_checked": quotes, "figures_checked": figures, "citations": citations, "dropped": unique[:300]}


def news_summary(found: dict | None, record: dict | None = None) -> dict:
    """News-gathering counts in one shape, from a code fan-out result, a model web-search result, or the
    lab record's news_summary, whichever is present (in that order)."""
    found = found or {}
    if "events" in found or "pages_read" in found:
        events = found.get("events") or []
        return {"searches": found.get("queries"), "pages_read": found.get("pages_read"), "claims": found.get("claims_kept"),
                "events": len(events), "corroborated": found.get("events_corroborated"),
                "search_results": found.get("search_results_returned"), "provider": found.get("search_provider"),
                "claims_dropped": (found.get("claims_dropped_unverified_quote") or 0) + (found.get("claims_dropped_stale") or 0)}
    items = found.get("items")
    if items is not None:
        return {"searches": None, "pages_read": None, "claims": len(items), "events": None,
                "corroborated": sum(1 for i in items if isinstance(i, dict) and i.get("corroboration") == "corroborated"),
                "search_results": found.get("search_results_returned"), "provider": "model web search",
                "claims_dropped": found.get("sources_cited_but_never_returned_and_dropped")}
    lab = (record or {}).get("news_summary") or {}
    if lab:
        return {"searches": ((record or {}).get("cost_usd") or {}).get("searches"), "pages_read": None, "claims": lab.get("items"),
                "events": None, "corroborated": lab.get("corroborated"), "search_results": None, "provider": "model web search", "claims_dropped": None}
    return {"searches": None, "pages_read": None, "claims": None, "events": None, "corroborated": None}


# ---- assembly --------------------------------------------------------------------------

def _runs(records: list, pool: dict | None) -> list:
    singles = (pool or {}).get("single_run_implied_returns") or []
    out = []
    for i, r in enumerate(records):
        conviction = r.get("conviction") or {}
        out.append({"run": r.get("variant") or chr(ord("a") + i),
                    "implied_return": singles[i] if i < len(singles) else implied_return(r.get("calculated")),
                    "conviction": conviction.get("level") if isinstance(conviction, dict) else conviction,
                    "roles": roles(r)})
    return out


def from_records(records: list, *, pool: dict | None, memo: dict | None, ledger=None, setup: str | None = None, since: str | None = None,
                 found: dict | None = None, status: str = "published", reason: str | None = None,
                 extra_dropped=(), seconds: float | None = None) -> dict:
    """The trace for a finished job. `records` may be partial (or empty) when the job failed."""
    first = records[0] if records else {}
    cik = first.get("cik") or (memo or {}).get("cik")
    variants = {r.get("variant") for r in records} or None
    rows = ledger_rows(ledger, cik=cik, setup=setup, since=since) if cik else []
    step_list = steps(rows, variants=variants)
    cost = round(sum(s["cost_usd"] for s in step_list), 4) if step_list else None
    lab_cost = sum(float(((r.get("cost_usd") or {}).get("total")) or 0) for r in records if isinstance(r.get("cost_usd"), dict))
    if cost is None and lab_cost:
        cost = round(lab_cost, 4)
    if seconds is None:
        lab_seconds = [float(r["seconds"]) for r in records if isinstance(r.get("seconds"), (int, float))]
        seconds = round(max(lab_seconds), 1) if lab_seconds else None
    memo = memo or {}
    return {
        "schema_version": SCHEMA, "status": status, "reason": reason,
        "ticker": first.get("ticker") or memo.get("ticker"), "company": first.get("company") or memo.get("company"),
        "written_on": first.get("written_on") or memo.get("written_on"), "cost_usd": cost, "seconds": seconds,
        "steps": step_list,
        "drivers": drivers(first or None, memo),
        "runs": _runs(records, pool),
        "calculation": calculation(pool, memo),
        "checks": check_summary(records, memo, extra_dropped=extra_dropped),
        "news": news_summary(found, first or None),
    }


def _work_files(work_dir: Path, cik: str, written_on: str) -> dict:
    prefix = f"{cik}.kea-{written_on}."
    out = {"research": [], "kpi": []}
    if not work_dir.is_dir():
        return out
    for path in sorted(work_dir.glob(prefix + "*.json")):
        try:
            data = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        part = path.name[len(prefix):-len(".json")]
        if part.startswith("research."):
            out["research"].append(data)
        elif part.startswith("kpi."):
            out["kpi"].append(data)
        else:
            out[part] = data
    return out


def from_published(memo: dict, *, work_dir: Path | None = None, ledger=None) -> dict:
    """A trace for a memo published before traces were kept: what the job's cached work files and the
    ledger still hold. Role outputs were not kept, and say so."""
    cik, written_on = memo.get("cik"), memo.get("written_on")
    work = _work_files(Path(work_dir), cik, written_on) if work_dir and cik and written_on else {"research": [], "kpi": []}
    record = {"cik": cik, "ticker": memo.get("ticker"), "company": memo.get("company"), "written_on": written_on}
    if work.get("drivers"):
        record["driver_steps"] = {"map": work["drivers"], "research": work["research"]}
    extra = []
    for kpi in work["kpi"]:
        for item in kpi.get("rejected") or []:
            extra.append({"what": f'driver reading from {kpi.get("release", "a results release")}: ' + (_short(json.dumps(item, ensure_ascii=False), 160) or ""),
                          "why": "its quote was not in the release, so the reading was not kept"})
    for item in work["research"]:
        if isinstance(item, dict) and item.get("sources_dropped"):
            extra.append({"what": f'{item["sources_dropped"]} source(s) for driver "{item.get("driver")}"',
                          "why": "cited by the model but never returned by the search"})
    trace = from_records([], pool=None, memo=memo, ledger=ledger, setup=f"kea-{written_on}" if written_on else None,
                         found=work.get("news"), extra_dropped=extra)
    trace["drivers"] = drivers(record if work.get("drivers") else None, memo)
    if work.get("drivers"):
        verdicts = {d.get("name"): d.get("what_history_shows") for d in memo.get("drivers") or []}
        for d in trace["drivers"]:
            if not d.get("verdict"):
                d["verdict"] = verdicts.get(d["name"])
    singles = memo.get("single_run_implied_returns") or []
    trace["runs"] = [{"run": chr(ord("a") + i), "implied_return": value, "conviction": None,
                      "roles": [{"role": title, "summary": NOT_RECORDED, "label": None, "implied_return": None, "text": None}
                                for _, title in ROLES]} for i, value in enumerate(singles)]
    trace["blind_spots"] = (work.get("blind") or {}).get("gaps")
    return trace
