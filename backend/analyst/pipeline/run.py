"""One researched, driver-first analysis of one company, published as the average of two runs.

Ported from analyst-lab/memo.py (company_file, checks, run_pro with the wider
document set and the driver steps) and analyst-lab/convictioncheck.py, November
2026. The steps and prompts are the lab's, unchanged: read the company's documents
once, search the news in three groups, map the drivers, test their history, research
each driver and the blind spots, then lead, forensic checker and opposing analyst,
then chair, twice. Code checks every quote, figure and citation; a run whose checks
fail is not published.

Design: docs/design/analyst.md
"""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timezone
import json
import re
import time

from .. import conviction as conviction_rules
from .. import drivers as driver_code
from .. import pricing, publish, ratings
from .. import trace as trace_builder
from ..desk import PipelineFailure
from .paths import ASSETS

EVIDENCE = ASSETS / "evidence"
CASE_KEYS = ("name", "weight", "earnings_growth", "return_on_new_investment", "advantage_years")


def coverage() -> dict:
    """Ticker -> CIK for every company with a frozen evidence file."""
    out = {}
    for path in sorted(EVIDENCE.glob("*.json")):
        try:
            company = json.loads(path.read_text())["company"]
        except (OSError, ValueError, KeyError):
            continue
        if company.get("ticker"):
            out[company["ticker"]] = company["cik"]
    return out


def _fresh(calc: dict) -> dict:
    cases = [{k: c[k] for k in CASE_KEYS} for c in calc["cases"]]
    return ratings.evaluate({"earnings_basis": "reported", "cases": cases}, share_price=calc["multiple_of_those_earnings_today"],
                            required_return=calc["required_return"], reported_earnings_per_share=1.0, revenue_per_share=None)


def conviction_level(calc: dict, lead_calc, figure_problems: int) -> dict:
    """Conviction for one run's calculated cases, re-evaluated at its stored multiple (earnings per share
    normalised to 1), with the lead's implied return when the lead stated cases."""
    out = _fresh(calc)
    base = next((c for c in out["cases"] if c["name"] == "base"), out["cases"][0])
    return conviction_rules.conviction_by_implied_return(
        implied_return=out["implied_annual_return"], required_return=calc["required_return"], base_case_implied_return=base["implied_return"],
        cases=out["cases"], figure_problems=figure_problems, calibration_spread=publish.calibration_spread(),
        lead_implied_return=_fresh(lead_calc)["implied_annual_return"] if lead_calc and lead_calc.get("cases") else None)


class Pipeline:
    """Callable as the desk's pipeline: (ticker, cik, progress) -> published memo."""

    def __init__(self, budget, *, today=None, transport=None, prices=None):
        from . import providers
        providers.configure(budget, transport)
        self.budget = budget
        # Latest daily closes (pricing.MarketCloses); None keeps the close frozen into the evidence file.
        self.prices = prices
        self.today = today
        self.coverage = coverage()
        # Companies outside the frozen set get evidence built on demand from the SEC's public filings.
        self.any_filer = True
        self.last_trace = None

    def take_trace(self):
        """The trace of the job that just finished (published or failed), once."""
        trace, self.last_trace = self.last_trace, None
        return trace

    def __call__(self, ticker: str, cik, progress) -> dict:
        collected = {"ticker": ticker, "cik": cik}
        since = datetime.now(timezone.utc).isoformat(timespec="seconds")
        started = time.time()
        self.last_trace = None
        try:
            memo = self._run(ticker, cik, progress, collected)
        except Exception as exc:
            reason = str(exc) if isinstance(exc, PipelineFailure) else "The analysis failed before it could be checked."
            self.last_trace = self._trace(collected, since, started, status="failed", reason=reason)
            raise
        self.last_trace = self._trace(collected, since, started, status="published")
        return memo

    def _trace(self, collected: dict, since: str, started: float, *, status: str, reason=None):
        """Everything the job computed, for the developer. Never lets a trace problem fail the job."""
        try:
            records = collected.get("records")
            if not records:
                records = [{"variant": variant, "cik": collected.get("cik"), "ticker": collected.get("ticker"), "company": collected.get("name"),
                            "written_on": collected.get("today"), "lead": w.get("lead"), "challenges": w.get("challenges"), "final": w.get("final"),
                            "driver_steps": collected.get("driver_steps")}
                           for variant, w in zip(("a", "b"), collected.get("written") or [])]
            return trace_builder.from_records(
                records, pool=collected.get("pool"), memo=collected.get("memo"), ledger=getattr(self.budget, "ledger", None),
                setup=collected.get("setup"), since=since, found=collected.get("found"), status=status, reason=reason,
                seconds=round(time.time() - started, 1))
        except Exception:
            return {"schema_version": trace_builder.SCHEMA, "status": status, "reason": reason, "ticker": collected.get("ticker"),
                    "company": collected.get("name"), "written_on": collected.get("today"), "steps": [], "drivers": [], "runs": [],
                    "calculation": None, "checks": None, "news": None, "trace_error": "The trace could not be assembled."}

    def _run(self, ticker: str, cik, progress, collected: dict) -> dict:
        from . import documents, driverstep, latest, news as news_step, providers, reader, roles, scenarios, wide
        from .check import check_figures
        from .memo_prompts import CHAIR_PRO, FORENSIC, LEAD_PRO, SKEPTIC, rules

        today = self.today or date.today().isoformat()
        setup = f"kea-{today}"
        if ticker in self.coverage:
            cik = cik or self.coverage[ticker]
            if self.coverage[ticker] != cik:
                raise PipelineFailure(f"The SEC identity sent for {ticker} doesn't match Kea's records.")
            from .evidence_build import EvidenceUnavailable, OnDemandEvidence, choose_evidence
            from .paths import LAB
            frozen = json.loads((EVIDENCE / f"{cik}.json").read_text())
            builder = OnDemandEvidence(LAB / "evidence", fetch=documents._sec_get, prices=self.prices, today=today)

            def reprice(ev):
                close = self.prices.latest_close(ticker) if self.prices is not None else None
                return pricing.reprice_evidence(ev, close)
            try:
                evidence, origin = choose_evidence(frozen, ticker=ticker, cik=cik, builder=builder, reprice=reprice)
            except EvidenceUnavailable as exc:
                raise PipelineFailure(str(exc)) from None
            if origin == "rebuilt":
                progress("reading", "Assembling ten years of filed figures")
        else:
            if not cik:
                raise PipelineFailure(f"Kea needs {ticker}'s SEC identity (CIK) to assemble its filed figures.")
            from .evidence_build import EvidenceUnavailable, OnDemandEvidence
            from .paths import LAB
            progress("reading", "Assembling ten years of filed figures")
            builder = OnDemandEvidence(LAB / "evidence", fetch=documents._sec_get, prices=self.prices, today=today)
            try:
                evidence = builder.load_or_build(ticker, cik)
            except EvidenceUnavailable as exc:
                raise PipelineFailure(str(exc)) from None
        collected["price"] = evidence["share_price"]
        name = evidence["company"]["short_name"]
        collected.update(cik=cik, name=name, today=today, setup=setup)

        progress("reading", f"Reading {name}'s latest annual and quarterly reports, results release and earnings call.")
        try:
            docs = documents.fetch_all(cik, ticker)
        except Exception:
            raise PipelineFailure("The SEC filings could not be fetched just now. Nothing was spent on writing; try again later.") from None
        release = next((d for d in docs if d["kind"] == "results-release"), None)
        progress("researching", f"Searching about twenty news topics on {name} at once and reading every page.")
        found = news_step.gather_news(cik, name, ticker, today, release and release["filed"], setup)
        collected["found"] = found
        progress("reading", "Reading last year's report, the proxy, recent 8-Ks, earlier calls and competitors' results.")
        docs, insiders = wide.fetch(cik, ticker, docs, today, found["competitors"])
        read = reader.read_all(cik, docs, "haiku", setup)
        file = {
            "figures": evidence,
            "documents": [{k: d.get(k) for k in ("doc_id", "kind", "period", "filed", "publisher", "about") if d.get(k) or k != "about"} for d in docs],
            "document_notes": [note for r in read for note in r["notes"]],
            "news": found["items"], "consensus": found["consensus"], "competitors": found["competitors"],
        }
        last_quarter = evidence["trailing_twelve_months"]["four_quarters_ending"]
        freshness = None
        if release and release["filed"] and (date.fromisoformat(release["filed"]) - date.fromisoformat(last_quarter)).days > 75:
            checked = latest.extract(cik, release, setup)
            file["figures"], freshness = latest.bring_up_to_date(evidence, checked, release)
            if not freshness["updated"]:
                file["figures_note"] = (f"The figures run to {last_quarter}. A results release filed {release['filed']} reports a later quarter "
                                        "that could not be brought into the figures. Take that quarter's numbers from the release and the call.")
        if insiders:
            file["figures"] = {**file["figures"], "insider_trades": insiders}
        evidence = file["figures"]
        shared = rules() + json.dumps(file, separators=(",", ":"))

        progress("researching", "Working out which few things decide this company's value, and checking each against its history.")
        drivers_found = driverstep.gather(cik, name, ticker, today, shared, setup)
        collected["driver_steps"] = {"map": drivers_found["map"], "history": drivers_found["history"],
                                     "blind_spots": drivers_found["blind_spots"], "research": drivers_found["research"]}
        block = {
            "drivers": [{**d, "history": drivers_found["history"]["drivers"].get(d["name"], "This driver's measure is not in the quarterly results release, so it has no verified history."),
                         "research": {"reading": r["reading"], "items": r["items"]}} for d, r in zip(drivers_found["map"]["drivers"], drivers_found["research"])],
            "results_by_quarter": drivers_found["history"]["results_by_quarter"],
            "blind_spots": {k: drivers_found["blind_spots"][k] for k in ("items", "gaps", "what_hurt_similar_companies", "driver_to_add", "driver_to_drop")},
        }
        file["news"] = file["news"] + [item for r in drivers_found["research"] for item in r["items"]] + drivers_found["blind_spots"]["items"]
        file["figures"] = evidence = {**evidence, "driver_history": drivers_found["history"]}
        head = "DRIVERS\n" + json.dumps(block, separators=(",", ":")) + "\n\n"
        dump = lambda obj: json.dumps(obj, indent=1)

        def ask(role: str, task: str, effort: str) -> dict:
            for attempt in (1, 2):
                text = providers.call("sonnet", shared, task, tag={"setup": setup, "cik": cik, "repeat": 1, "role": role, "attempt": attempt}, effort=effort)
                try:
                    parsed = providers.parse_json(text)
                except ValueError:
                    continue
                if "scenarios" in parsed:
                    parsed["calculated_by_code"] = scenarios.evaluate(parsed["scenarios"], evidence)
                return parsed
            raise PipelineFailure(f"The {role.split(':')[0]} step did not return a readable answer twice, so nothing was published.")

        def write(variant: str) -> dict:
            lead = ask(f"lead:{variant}", head + LEAD_PRO, "high")
            with ThreadPoolExecutor(2) as pool:
                f1 = pool.submit(ask, f"forensic:{variant}", head + FORENSIC.replace("{case}", dump(lead)), "medium")
                f2 = pool.submit(ask, f"skeptic:{variant}", head + SKEPTIC.replace("{case}", dump(lead)), "medium")
                challenges = {"forensic": f1.result(), "skeptic": f2.result()}
            final = ask(f"chair:{variant}", head + CHAIR_PRO.replace("{case}", dump(lead)).replace("{challenges}", dump(challenges)), "high")
            return {"lead": lead, "challenges": challenges, "final": final}

        progress("writing", "Writing the case twice, independently: a lead analyst, a forensic checker, an opposing analyst and a chair.")
        with ThreadPoolExecutor(2) as pool:
            written = list(pool.map(write, ("a", "b")))
        collected["written"] = written

        progress("checking", "Checking every quote against the filings, every figure against the numbers, and every citation.")
        records = []
        collected["records"] = records
        for variant, w in zip(("a", "b"), written):
            result = checks(cik, w["final"], file, w["lead"], documents=documents, reader=reader, check_figures=check_figures)
            calc = w["final"].get("calculated_by_code") or {}
            failed = [name for name, part in result.items() if not part["pass"]]
            if not calc.get("cases") or failed:
                raise PipelineFailure("The analysis didn't pass Kea's checks (" + ", ".join(f.split("_", 1)[-1] for f in failed or ["calculation"])
                                      + "), so nothing was published.")
            records.append({
                "variant": variant, "cik": cik, "ticker": ticker, "company": name, "written_on": today,
                "share_price": evidence["share_price"], "calculated": calc,
                "conviction": conviction_level(calc, w["lead"].get("calculated_by_code"), len(result["2_figures"]["problems"])),
                "checks": result, "figures_freshness": freshness,
                "documents": [{**{k: d.get(k) for k in ("doc_id", "kind", "period", "filed", "about", "short") if d.get(k) is not None or k not in ("about", "short")},
                               "notes_kept": len(r["notes"])} for d, r in zip(docs, read)],
                "driver_steps": {"map": drivers_found["map"], "history": drivers_found["history"], "blind_spots": drivers_found["blind_spots"],
                                 "research": drivers_found["research"]},
                "final": w["final"], "lead": w["lead"], "challenges": w["challenges"],
                "sources": {"notes": {n["id"]: {"doc": n["doc"], "quote": n["quote"]} for n in file["document_notes"]},
                            "news": {n["id"]: {"claim": n.get("claim") or n.get("summary") or n.get("what_matters"), "corroboration": n["corroboration"],
                                               "urls": [s["url"] for s in n["sources"]]} for n in file["news"] + file["competitors"] + [file["consensus"]]}},
            })
        pool_view = publish.pool_runs(records)
        collected["pool"] = pool_view
        rep = publish.representative(records, pool_view)
        place = {"label": rep["calculated"].get("rating") or "Hold", "rank": 0, "ranked_among": 0}  # the desk re-ranks on every read
        memo = publish.contract(rep, pool_view, place, runs=len(records))
        memo["implied_gap"] = publish.gap(pool_view)
        memo["price_source"] = (evidence.get("share_price") or {}).get("source", pricing.STORED_SOURCE)
        collected["memo"] = memo
        return memo


def _strings(node) -> list:
    if isinstance(node, str):
        return [node]
    if isinstance(node, dict):
        return [s for value in node.values() for s in _strings(value)]
    if isinstance(node, list):
        return [s for value in node for s in _strings(value)]
    return []


def _citations(node) -> list:
    out = []
    if isinstance(node, dict):
        for key, value in node.items():
            out += [str(v) for v in value] if key == "citations" and isinstance(value, list) else _citations(value)
    elif isinstance(node, list):
        for value in node:
            out += _citations(value)
    return out


def checks(cik: str, final: dict, file: dict, lead=None, *, documents, reader, check_figures) -> dict:
    """The pass conditions code can decide (analyst-lab/memo.py checks, driver-first)."""
    memo = final.get("memo") or {}
    folded = {d["doc_id"]: reader.fold(documents.text_of(cik, d["doc_id"])) for d in file["documents"]}
    notes = {n["id"]: n for n in file["document_notes"]}
    news = {n["id"]: n for n in file["news"] + file["competitors"] + [file["consensus"]]}
    quotes = [(q.get("note_id"), str(q.get("quote", ""))) for q in memo.get("quotes_used") or [] if isinstance(q, dict)]
    for text in _strings(memo) + _strings(final.get("scenarios") or {}):
        for passage in re.findall(r'[“"]([^”"]{30,})[”"]', text):
            if len(passage.split()) >= 6:
                quotes.append((None, passage))
    bad_quotes = []
    for note_id, quote in quotes:
        doc = notes.get(note_id, {}).get("doc")
        pool = [folded[doc]] if doc in folded else list(folded.values())
        if not any(reader.quote_found(quote, text) for text in pool):
            bad_quotes.append({"note_id": note_id, "quote": quote})
    figure_check = check_figures(final.get("figures_cited"), {**file["figures"], "_calculated": [
        final.get("calculated_by_code"), (lead or {}).get("calculated_by_code")]})
    cited = _citations(final.get("memo")) + _citations(final.get("scenarios"))
    unknown = sorted({c for c in cited if c not in notes and c not in news})
    uncited = [item for key in ("reasons", "risks") for item in memo.get(key) or [] if not (isinstance(item, dict) and item.get("citations"))]
    declared = set(memo.get("single_source_claims") or [])
    undeclared = []
    for holder in (memo.get("reasons") or []) + (memo.get("risks") or []) + [memo.get("competitors") or {}, memo.get("versus_consensus") or {}]:
        ids = [c for c in (holder.get("citations") or []) if c in notes or c in news] if isinstance(holder, dict) else []
        if ids and all(c in news and news[c]["corroboration"] != "corroborated" for c in ids) and not all(c in declared for c in ids):
            undeclared.append(ids)
    cases = (final.get("scenarios") or {}).get("cases") or []
    dated = [c for c in memo.get("change_conditions") or [] if isinstance(c, dict) and re.match(r"\d{4}-\d{2}-\d{2}$", str(c.get("check_by", "")))
             and c.get("measure") and c.get("threshold")]
    structure = {
        "what the price assumes": bool(memo.get("what_the_price_assumes")),
        "one to three reasons": 1 <= len(memo.get("reasons") or []) <= 3,
        "at least one risk": bool(memo.get("risks")),
        "three dated change conditions": len(dated) >= 3,
        "competitors": bool((memo.get("competitors") or {}).get("summary")),
        "versus consensus": isinstance((memo.get("versus_consensus") or {}).get("differs"), bool) and bool((memo.get("versus_consensus") or {}).get("how")),
        "three cases, each with a build": len(cases) == 3 and all(
            isinstance(c.get("build"), dict) and all(c["build"].get(k) for k in ("revenue", "margin", "how_this_gives_the_earnings_growth")) for c in cases),
        "a calculated rating": bool((final.get("calculated_by_code") or {}).get("rating")),
    }
    found = driver_code.check_structure(memo.get("drivers") or [], cases, [c for c in memo.get("change_conditions") or [] if isinstance(c, dict)],
                                        set(notes) | set(news))
    detail = found.pop("detail")
    return {
        "5_drivers": {**found, "detail": detail, "pass": all(found.values())},
        "1_quotes": {"checked": len(quotes), "not_found": bad_quotes, "pass": not bad_quotes},
        "2_figures": {**figure_check["counts"], "total": figure_check["total"], "problems": figure_check["problems"],
                      "pass": figure_check["counts"]["wrong"] == 0 and figure_check["counts"]["untraceable"] == 0},
        "3_sources": {"citations": len(cited), "unknown_ids": unknown, "reasons_or_risks_without_citation": len(uncited),
                      "single_source_claims_not_declared": undeclared, "pass": not unknown and not uncited and not undeclared},
        "4_structure": {**structure, "pass": all(structure.values())},
    }
