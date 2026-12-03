"""The researched memo: documents read once, a capped news search, a company
file shared by four roles, and checks done by code.

  python memo.py            # the three test companies, once each
  python memo.py score      # score stored memos against the pass conditions

The companies, the pass conditions and the stop rule were fixed in
docs/ANALYST-BUILD-PLAN.md before this was run. Each memo is written to
memos/<ticker>.json and memos/<ticker>.md and is not redone if it exists.
"""
from __future__ import annotations

import json
import re
import sys
import time
from datetime import date
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import convictioncheck
import documents
import driverstep
import latest
import news as news_step
import providers
import reader
import roles
import scenarios
import wide
from check import check_figures

LAB = Path(__file__).resolve().parent
MEMOS = LAB / "memos-v1"   # the first run; memos-v2 holds the cost-fix rerun, which did not help
SETUP = "memo-v1"
NEWS_SETUP = "memo-v1"   # a rerun that changes only the figures reuses the same news
TODAY = "2026-11-26"
COMPANIES = [("0001045810", "NVDA"), ("0001636222", "WING"), ("0001874178", "RIVN"),
             ("0001652044", "GOOGL"), ("0000320193", "AAPL"), ("0000707549", "LRCX")]
COST_LIMIT_USD = 0.75
PRO = False    # the driver-first analyst: python memo.py pro NVDA WING RIVN GOOGL AAPL LRCX
SPEND_STOP_USD = 145.0
WIDE = False   # the wider-evidence test: python memo.py rerun memo-wide memos-v4 NVDA WING RIVN

WIDE_DOCUMENTS = """"document_notes" are notes taken from primary documents, listed under "documents". Each note has an id, a point, and a quote that code has confirmed appears word for word in the document. The id's prefix says which document it came from:
- AR, QR, RR, EC: the company's latest annual report, quarterly report, results release and earnings call.
- PA: LAST YEAR'S annual report. Use it to see what changed: targets met or missed, risks added or dropped.
- E2, E3: the two EARLIER earnings calls. Use them to judge whether management did what it said it would; say so in the memo where its record matters to a case.
- PX: the proxy statement: how management is paid, what it owns, and governance.
- CU: the 8-K reports since the last periodic report: events between reports.
- C1, C2: a COMPETITOR's own latest results release (named under "documents" as "about"). These are the competitor's words about itself. Prefer them to news when describing competitors.

"figures" also carries "insider_trades": open-market buying and selling by officers and directors over the last 180 days, totalled by code from SEC filings. Cite its numbers in "figures_cited" like any other figure.
"""

INTRO = """THE COMPANY FILE HAS FOUR PARTS.

"figures" is the evidence file described below: reported numbers and ratios calculated by code.

"document_notes" are notes taken from the company's own documents, listed under "documents": its latest annual report, quarterly report, results release and earnings call. Each note has an id, a point, and a quote that code has confirmed appears word for word in the document. These are primary sources.

"news" holds recent items found by web search, each with an id, its sources and a "corroboration" label set by code: "corroborated" means two or more different sites reported it, "single source" means one. "consensus" and "competitors" come from the same search.

The figures may carry a "figures_note". It says either that code has brought the trailing figures and the starting earnings up to date from the latest results release, in which case use them as they are and do not adjust your cases for stale earnings; or that a later quarter could not be brought in, in which case take that quarter's numbers from the release and the call, cite them by note id, and consider "normal_margin" as the earnings basis so the cases start from current earnings.

How to cite. A number from "figures" goes in "figures_cited" as before. Anything from a document or from news is cited by its id (for example "RR-4", "EC-12", "N-3") in the "citations" list beside the claim; do not put those numbers in "figures_cited". A claim that rests only on single-source news must be listed in "single_source_claims". If you quote a document, use the note's quote exactly and list it in "quotes_used". Do not use company-specific facts from memory: if it is not in the file, it is a data gap.

"""

MEMO_SCHEMA = roles.CASE_SCHEMA.replace(
    '"reasoning": "why this growth, this return and this many years"}]},',
    '"reasoning": "why this growth, this return and this many years",\n'
    '                          "build": {"revenue": "what revenue does over the advantage period and why: volumes, prices, customers, market share",\n'
    '                                    "margin": "where the margin goes and why",\n'
    '                                    "share_count": "buybacks or dilution",\n'
    '                                    "how_this_gives_the_earnings_growth": "the arithmetic in words, from revenue and margin to earnings per share"},\n'
    '                          "citations": ["ids"]}]},'
).rstrip().rstrip("}") + """ "memo": {
   "what_the_price_assumes": "one or two plain sentences a non-specialist can follow",
   "reasons": [{"reason": "one plain sentence on why you disagree with the price, or agree with it", "citations": ["ids"]}],   // at most three
   "risks": [{"risk": "one plain sentence", "citations": ["ids"]}],   // what could make the call wrong
   "change_conditions": [{"condition": "what would change the call", "measure": "the reported number or event to watch", "threshold": "the level that triggers it", "check_by": "YYYY-MM-DD", "where_it_will_be_reported": "..."}],   // at least three, each checkable on a date
   "competitors": {"summary": "who competes and how the company stands against them", "citations": ["ids"]},
   "versus_consensus": {"consensus_view": "what analysts expect", "differs": true or false, "how": "where this memo differs, or a plain statement that it does not", "citations": ["ids"]},
   "quotes_used": [{"note_id": "id", "quote": "the note's quote, exactly"}],
   "single_source_claims": ["ids of single-source news items this memo relies on"]
 }
}"""
assert '"build"' in MEMO_SCHEMA and '"memo"' in MEMO_SCHEMA

def _pro_schema() -> str:
    out = MEMO_SCHEMA
    for old, new in (
        ('                          "citations": ["ids"]}]},',
         '                          "driver_settings": [{"driver": "the driver\'s name exactly as in memo.drivers", "setting": "what this driver does in this case, with a number"}],   // one for every driver\n'
         '                          "citations": ["ids"]}]},'),
        ('"check_by": "YYYY-MM-DD", ', '"driver": "the name of the driver this watches, exactly as in memo.drivers", "check_by": "YYYY-MM-DD", '),
        ('   "what_the_price_assumes": "one or two plain sentences a non-specialist can follow",',
         '   "what_the_price_assumes": "one or two plain sentences a non-specialist can follow",\n'
         '   "drivers": [{"name": "as in the DRIVERS block, or a driver you added from the blind-spot review", "why_it_matters": "one plain sentence",\n'
         '                "what_the_price_assumes": "...", "current_reading": {"summary": "level and direction now, in plain words", "direction": "improving | steady | worsening | unclear", "citations": ["ids"]},\n'
         '                "what_history_shows": "what the record says about this driver, in one sentence", "unknowable": true or false, "why_unknowable": "only if unknowable"}],   // three to six\n'
         '   "blind_spots_dealt_with": [{"gap": "...", "what_was_done": "used in which case or risk, or why it does not matter"}],'),
    ):
        assert old in out, old[:50]
        out = out.replace(old, new, 1)
    return out


PRO_SCHEMA = _pro_schema()
LEAD_PRO = roles.LEAD.replace(roles.CASE_SCHEMA, PRO_SCHEMA) + "\n\nThe memo block is what a reader sees first, so write it in plain words. Every reason and every risk needs at least one citation. Build every case from the drivers."
CHAIR_PRO = roles.CHAIR.replace(roles.CASE_SCHEMA, PRO_SCHEMA) + "\n\nReturn the complete memo block as it should be published, including the drivers, corrected for any challenge you accept."

LEAD = roles.LEAD.replace(roles.CASE_SCHEMA, MEMO_SCHEMA) + "\n\nThe memo block is what a reader sees first, so write it in plain words. Every reason and every risk needs at least one citation."
FORENSIC = roles.FORENSIC.replace("\n\nTHE LEAD ANALYST'S CASE", " Also test whether each cited note or news item says what the lead claims it says, and flag any claim that rests on single-source news without saying so.\n\nTHE LEAD ANALYST'S CASE")
SKEPTIC = roles.SKEPTIC
CHAIR = roles.CHAIR.replace(roles.CASE_SCHEMA, MEMO_SCHEMA) + "\n\nReturn the complete memo block as it should be published, corrected for any challenge you accept."


PRO_NOTE = """The rules above are how this analyst reasons. Apply them throughout.

THE DRIVERS. Your task message begins with a "DRIVERS" block built before you were asked anything:
- "drivers": the variables that decide this company's value, each with what the price assumes about it.
- Each driver's "history": its own reported number by quarter, taken from the company's last sixteen results releases and verified by code, and "moved_with_results": whether it went with revenue growth or operating margin, in level and in quarter-to-quarter change. This is a small sample: treat it as a check on the driver, not as proof either way. If a driver "did not move with results in the record", say how much weight you still put on it and why. Numbers from the history are figures: cite them in "figures_cited" with field "driver_history".
- Each driver's "research": a current reading found by a search aimed at that driver alone. Its items have ids beginning D (for example "D2-3") and carry the same corroboration labels as news. Cite them like news.
- "blind_spots": what a specialist said was missing, with items whose ids begin B, what has hurt similar companies, and possibly a driver to add or drop. Deal with each gap: use it, or say why it does not matter.

Build the whole memo on the drivers. Give each driver a current reading with citations, or declare it unknowable and say why. In each case, say what every driver does, with a number. Tie each change condition to the driver it watches. Evidence that bears on no driver should not carry the argument.

"""

def rules() -> str:
    text = roles.SHARED_RULES
    for old, new in (
        ("The evidence file below is everything known for this exercise. It was built",
         "The company file below is everything known for this exercise. Its figures part was built"),
        ("- Do not use facts about this company from memory that are dated after the latest period in the file. General knowledge of the business and its industry is fine and should be labelled as such.",
         "- Do not use facts about this company from memory. General knowledge of the industry is fine and should be labelled as such."),
        ("EVIDENCE FILE\n", "COMPANY FILE\n"),
    ):
        assert old in text
        text = text.replace(old, new)
    intro = INTRO
    if WIDE:
        start, end = intro.index('"document_notes" are notes'), intro.index('"news" holds')
        intro = intro[:start] + WIDE_DOCUMENTS + "\n" + intro[end:]
        intro = intro.replace("THE COMPANY FILE HAS FOUR PARTS.", "THE COMPANY FILE HAS FOUR PARTS. It is wider than a single quarter's documents: use the whole of it.")
    if PRO:
        return driverstep.DOCTRINE + "\n\n" + PRO_NOTE + intro + text
    return intro + text


def company_file(cik: str, ticker: str) -> tuple[dict, dict]:
    evidence = json.loads((LAB / "evidence" / f"{cik}.json").read_text())
    docs = documents.fetch_all(cik, ticker)
    release = next((d for d in docs if d["kind"] == "results-release"), None)
    insiders = None
    if WIDE:   # news first, because it names the competitors whose filings are then fetched
        found = news_step.gather_wide(cik, evidence["company"]["short_name"], ticker, TODAY, release and release["filed"], NEWS_SETUP)
        docs, insiders = wide.fetch(cik, ticker, docs, TODAY, found["competitors"])
    else:
        found = news_step.gather(cik, evidence["company"]["short_name"], ticker, TODAY, release and release["filed"], NEWS_SETUP)
    read = reader.read_all(cik, docs, "haiku", SETUP)
    file = {
        "figures": evidence,
        "documents": [{k: d.get(k) for k in ("doc_id", "kind", "period", "filed", "publisher", "about") if d.get(k) or k != "about"} for d in docs],
        "document_notes": [note for r in read for note in r["notes"]],
        "news": found["items"], "consensus": found["consensus"], "competitors": found["competitors"],
    }
    last_quarter = evidence["trailing_twelve_months"]["four_quarters_ending"]
    # A release reports the quarter that ended shortly before it was filed. If the figures stop more
    # than 75 days before the release, that quarter is missing from them: bring the trailing figures
    # up to date from the release, checked by code, or say plainly that they are behind.
    freshness = None
    if release and release["filed"] and (date.fromisoformat(release["filed"]) - date.fromisoformat(last_quarter)).days > 75:
        checked = latest.extract(cik, release, SETUP)
        file["figures"], freshness = latest.bring_up_to_date(evidence, checked, release)
        if not freshness["updated"]:
            file["figures_note"] = (f"The figures run to {last_quarter}. A results release filed {release['filed']} reports a later quarter "
                                    "that could not be brought into the figures. Take that quarter's numbers from the release and the call.")
    if insiders:
        file["figures"] = {**file["figures"], "insider_trades": insiders}
    return file, {"docs": docs, "read": read, "news": found, "freshness": freshness}


def _ask(cik: str, shared: str, evidence: dict, role: str, task: str, effort: str) -> dict:
    for attempt in (1, 2):
        text = providers.call("sonnet", shared, task, tag={"setup": SETUP, "cik": cik, "repeat": 1, "role": role, "attempt": attempt}, effort=effort)
        try:
            parsed = providers.parse_json(text)
        except ValueError:
            continue
        if "scenarios" in parsed:
            parsed["calculated_by_code"] = scenarios.evaluate(parsed["scenarios"], evidence)
        return parsed
    raise providers.ProviderError(f"{role} did not return valid JSON twice.")


def _strings(node) -> list[str]:
    if isinstance(node, str):
        return [node]
    if isinstance(node, dict):
        return [s for value in node.values() for s in _strings(value)]
    if isinstance(node, list):
        return [s for value in node for s in _strings(value)]
    return []


def _citations(node) -> list[str]:
    out = []
    if isinstance(node, dict):
        for key, value in node.items():
            if key == "citations" and isinstance(value, list):
                out += [str(v) for v in value]
            else:
                out += _citations(value)
    elif isinstance(node, list):
        for value in node:
            out += _citations(value)
    return out


def checks(cik: str, final: dict, file: dict, lead: dict | None = None) -> dict:
    """The pass conditions that code can decide."""
    memo = final.get("memo") or {}
    folded = {d["doc_id"]: reader.fold(documents.text_of(cik, d["doc_id"])) for d in file["documents"]}
    notes = {n["id"]: n for n in file["document_notes"]}
    news = {n["id"]: n for n in file["news"] + file["competitors"] + [file["consensus"]]}

    # 1. Quotes: the ones declared, plus any passage of six or more words inside
    # quotation marks anywhere in the published memo.
    quotes = [(q.get("note_id"), str(q.get("quote", ""))) for q in memo.get("quotes_used") or [] if isinstance(q, dict)]
    for text in _strings(memo) + _strings((final.get("scenarios") or {})):
        for passage in re.findall(r'[“"]([^”"]{30,})[”"]', text):
            if len(passage.split()) >= 6:
                quotes.append((None, passage))
    bad_quotes = []
    for note_id, quote in quotes:
        doc = notes.get(note_id, {}).get("doc")
        pool = [folded[doc]] if doc in folded else list(folded.values())
        if not any(reader.quote_found(quote, text) for text in pool):
            bad_quotes.append({"note_id": note_id, "quote": quote})

    # 2. Figures.
    figure_check = check_figures(final.get("figures_cited"), {**file["figures"], "_calculated": [
        # The chair may quote what the lead's cases gave before it changed them; code calculated those too.
        final.get("calculated_by_code"), (lead or {}).get("calculated_by_code")]})

    # 3. Sources: every id exists; every reason and risk is cited; a claim resting
    # only on single-source news is declared as such.
    cited = _citations(final.get("memo")) + _citations(final.get("scenarios"))
    unknown = sorted({c for c in cited if c not in notes and c not in news})
    uncited = [item for key in ("reasons", "risks") for item in memo.get(key) or [] if not (isinstance(item, dict) and item.get("citations"))]
    declared = set(memo.get("single_source_claims") or [])
    undeclared = []
    for holder in (memo.get("reasons") or []) + (memo.get("risks") or []) + [memo.get("competitors") or {}, memo.get("versus_consensus") or {}]:
        ids = [c for c in (holder.get("citations") or []) if c in notes or c in news] if isinstance(holder, dict) else []
        if ids and all(c in news and news[c]["corroboration"] != "corroborated" for c in ids) and not all(c in declared for c in ids):
            undeclared.append(ids)

    # 4. Structure.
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
    driver_check = None
    if PRO:
        from backend.analyst import drivers as driver_code
        found = driver_code.check_structure(memo.get("drivers") or [], cases, [c for c in memo.get("change_conditions") or [] if isinstance(c, dict)],
                                            set(notes) | set(news))
        detail = found.pop("detail")
        driver_check = {**found, "detail": detail, "pass": all(found.values())}
    return {
        **({"5_drivers": driver_check} if driver_check else {}),
        "1_quotes": {"checked": len(quotes), "not_found": bad_quotes, "pass": not bad_quotes},
        "2_figures": {**figure_check["counts"], "total": figure_check["total"], "problems": figure_check["problems"],
                      "pass": figure_check["counts"]["wrong"] == 0 and figure_check["counts"]["untraceable"] == 0},
        "3_sources": {"citations": len(cited), "unknown_ids": unknown, "reasons_or_risks_without_citation": len(uncited),
                      "single_source_claims_not_declared": undeclared, "pass": not unknown and not uncited and not undeclared},
        "4_structure": {**structure, "pass": all(structure.values())},
    }


def cost_of(cik: str) -> dict:
    rows = [json.loads(line) for line in providers.LEDGER.read_text().splitlines() if line.strip()]
    rows = [r for r in rows if r.get("setup") == SETUP and r.get("cik") == cik]
    stage = lambda r: ("reading" if str(r["role"]).startswith("read:") else "news" if str(r["role"]).startswith("news")
                       else "drivers" if str(r["role"]).startswith(("driver", "blind")) else "memo roles")
    out = {"reading": 0.0, "news": 0.0, "drivers": 0.0, "memo roles": 0.0}
    for r in rows:
        out[stage(r)] += r["cost_usd"]
    out = {k: round(v, 4) for k, v in out.items()}
    out["total"] = round(sum(out.values()), 4)
    out["input_tokens"] = sum(r["input_tokens"] for r in rows)
    out["cached_input_tokens"] = sum(r["cached_input_tokens"] for r in rows)
    out["output_tokens"] = sum(r["output_tokens"] for r in rows)
    out["searches"] = sum(r.get("searches", 0) for r in rows)
    return out


def _conviction(final: dict, lead: dict, figure_problems: int) -> dict:
    """Conviction on the implied return; see backend/analyst/conviction.py."""
    return convictioncheck.level(final["calculated_by_code"], lead.get("calculated_by_code"), figure_problems)


def run(cik: str, ticker: str) -> dict:
    path = MEMOS / f"{ticker}.json"
    if path.exists():
        return json.loads(path.read_text())
    started = time.time()
    file, parts = company_file(cik, ticker)
    evidence = file["figures"]
    shared = rules() + json.dumps(file, separators=(",", ":"))
    dump = lambda obj: json.dumps(obj, indent=1)
    lead = _ask(cik, shared, evidence, "lead", LEAD, "high")
    with ThreadPoolExecutor(2) as pool:
        f1 = pool.submit(_ask, cik, shared, evidence, "forensic", FORENSIC.replace("{case}", dump(lead)), "medium")
        f2 = pool.submit(_ask, cik, shared, evidence, "skeptic", SKEPTIC.replace("{case}", dump(lead)), "medium")
        challenges = {"forensic": f1.result(), "skeptic": f2.result()}
    final = _ask(cik, shared, evidence, "chair", CHAIR.replace("{case}", dump(lead)).replace("{challenges}", dump(challenges)), "high")
    result = checks(cik, final, file, lead)
    calc = final.get("calculated_by_code") or {}
    record = {
        "setup": SETUP, "cik": cik, "ticker": ticker, "company": evidence["company"]["short_name"], "written_on": TODAY,
        "share_price": evidence["share_price"], "rating": calc.get("rating"), "calculated": calc,
        "conviction": _conviction(final, lead, len(result["2_figures"]["problems"])) if calc.get("rating") else None,
        "checks": result, "figures_freshness": parts["freshness"], "cost_usd": cost_of(cik), "seconds": round(time.time() - started, 1),
        "documents": [{**{k: d.get(k) for k in ("doc_id", "kind", "period", "filed", "approx_tokens", "about", "short") if d.get(k) is not None or k not in ("about", "short")},
                       "notes_kept": len(r["notes"]), "quotes_dropped": r["quotes_not_found_and_dropped"]} for d, r in zip(parts["docs"], parts["read"])],
        "news_summary": {"items": len(file["news"]), "corroborated": sum(n["corroboration"] == "corroborated" for n in file["news"]),
                         "by_topic": {t: sum(n.get("topic") == t for n in file["news"]) for t in sorted({n.get("topic") for n in file["news"]})},
                         "sources_dropped": parts["news"]["sources_cited_but_never_returned_and_dropped"]},
        "final": final, "lead": lead, "challenges": challenges,
        "sources": {"notes": {n["id"]: {"doc": n["doc"], "quote": n["quote"]} for n in file["document_notes"]},
                    "news": {n["id"]: {"claim": n.get("claim") or n.get("summary") or n.get("what_matters"), "corroboration": n["corroboration"],
                                       "urls": [s["url"] for s in n["sources"]]} for n in file["news"] + file["competitors"] + [file["consensus"]]}},
    }
    MEMOS.mkdir(exist_ok=True)
    path.write_text(json.dumps(record, indent=1))
    (MEMOS / f"{ticker}.md").write_text(render(record))
    return record


def run_pro(cik: str, ticker: str, variants: tuple = ("a", "b")) -> list[dict]:
    """The driver-first memo, written once per variant from the same driver map and evidence."""
    done = [MEMOS / f"{ticker}-{v}.json" for v in variants]
    if all(p.exists() for p in done):
        return [json.loads(p.read_text()) for p in done]
    if providers.spent() >= SPEND_STOP_USD:
        raise providers.BudgetExceeded(f"Spend has reached ${providers.spent():.2f}; the test stops at ${SPEND_STOP_USD:.0f}.")
    started = time.time()
    file, parts = company_file(cik, ticker)
    evidence = file["figures"]
    shared = rules() + json.dumps(file, separators=(",", ":"))   # fixed before the driver steps, so every call reuses one cached prefix
    found = driverstep.gather(cik, evidence["company"]["short_name"], ticker, TODAY, shared, SETUP)
    block = {
        "drivers": [{**d, "history": found["history"]["drivers"].get(d["name"], "This driver's measure is not in the quarterly results release, so it has no verified history."),
                     "research": {"reading": r["reading"], "items": r["items"]}} for d, r in zip(found["map"]["drivers"], found["research"])],
        "results_by_quarter": found["history"]["results_by_quarter"],
        "blind_spots": {k: found["blind_spots"][k] for k in ("items", "gaps", "what_hurt_similar_companies", "driver_to_add", "driver_to_drop")},
    }
    # For the checks, driver research and blind-spot items are sources like news, and the verified history is part of the figures.
    file["news"] = file["news"] + [item for r in found["research"] for item in r["items"]] + found["blind_spots"]["items"]
    file["figures"] = evidence = {**evidence, "driver_history": found["history"]}
    head = "DRIVERS\n" + json.dumps(block, separators=(",", ":")) + "\n\n"
    dump = lambda obj: json.dumps(obj, indent=1)
    prepared = round(time.time() - started, 1)

    def write(variant: str) -> dict:
        path = MEMOS / f"{ticker}-{variant}.json"
        if path.exists():
            return json.loads(path.read_text())
        began = time.time()
        lead = _ask(cik, shared, evidence, f"lead:{variant}", head + LEAD_PRO, "high")
        with ThreadPoolExecutor(2) as pool:
            f1 = pool.submit(_ask, cik, shared, evidence, f"forensic:{variant}", head + FORENSIC.replace("{case}", dump(lead)), "medium")
            f2 = pool.submit(_ask, cik, shared, evidence, f"skeptic:{variant}", head + SKEPTIC.replace("{case}", dump(lead)), "medium")
            challenges = {"forensic": f1.result(), "skeptic": f2.result()}
        final = _ask(cik, shared, evidence, f"chair:{variant}", head + CHAIR_PRO.replace("{case}", dump(lead)).replace("{challenges}", dump(challenges)), "high")
        result = checks(cik, final, file, lead)
        calc = final.get("calculated_by_code") or {}
        record = {
            "setup": SETUP, "variant": variant, "cik": cik, "ticker": ticker, "company": evidence["company"]["short_name"], "written_on": TODAY,
            "share_price": evidence["share_price"], "rating": calc.get("rating"), "calculated": calc,
            "conviction": _conviction(final, lead, len(result["2_figures"]["problems"])) if calc.get("rating") else None,
            "checks": result, "figures_freshness": parts["freshness"], "cost_usd": cost_of(cik), "seconds": round(time.time() - began + prepared, 1),
            "documents": [{**{k: d.get(k) for k in ("doc_id", "kind", "period", "filed", "approx_tokens", "about", "short") if d.get(k) is not None or k not in ("about", "short")},
                           "notes_kept": len(r["notes"]), "quotes_dropped": r["quotes_not_found_and_dropped"]} for d, r in zip(parts["docs"], parts["read"])],
            "news_summary": {"items": len(parts["news"]["items"]), "corroborated": sum(n["corroboration"] == "corroborated" for n in parts["news"]["items"])},
            "driver_steps": {"map": found["map"], "history": found["history"], "blind_spots": found["blind_spots"],
                             "research": [{k: r[k] for k in ("driver", "reading", "urls", "sources_dropped", "unreadable_reply")} | {"items": len(r["items"]),
                                          "corroborated": sum(i["corroboration"] == "corroborated" for i in r["items"])} for r in found["research"]]},
            "final": final, "lead": lead, "challenges": challenges,
            "sources": {"notes": {n["id"]: {"doc": n["doc"], "quote": n["quote"]} for n in file["document_notes"]},
                        "news": {n["id"]: {"claim": n.get("claim") or n.get("summary") or n.get("what_matters"), "corroboration": n["corroboration"],
                                           "urls": [s["url"] for s in n["sources"]]} for n in file["news"] + file["competitors"] + [file["consensus"]]}},
        }
        MEMOS.mkdir(exist_ok=True)
        path.write_text(json.dumps(record, indent=1))
        return record

    with ThreadPoolExecutor(len(variants)) as pool:
        return list(pool.map(write, variants))


def _pct(x) -> str:
    return f"{x * 100:+.0f}%" if isinstance(x, (int, float)) else "n/a"


def render(r: dict) -> str:
    """The memo as a reader would see it: one screen first, detail after."""
    final, calc, memo = r["final"], r["calculated"], r["final"].get("memo") or {}
    levels = calc.get("price_levels_for_a_three_year_hold") or {}
    cite = lambda item: (" [" + ", ".join(item.get("citations") or []) + "]") if isinstance(item, dict) and item.get("citations") else ""
    lines = [f'# {r["company"]} ({r["ticker"]}): {r["rating"]}, {(r["conviction"] or {}).get("level", "n/a")} conviction', "",
             f'**${r["share_price"]["usd"]} at the {r["share_price"]["close_date"]} close · three-year view · buy below ${levels.get("buy_below")}**', "",
             f'**What the price assumes.** {memo.get("what_the_price_assumes", "")}', "", "**Why**", ""]
    lines += [f'{i}. {item.get("reason")}{cite(item)}' for i, item in enumerate(memo.get("reasons") or [], 1)]
    lines += ["", "**What could make this wrong**", ""] + [f'- {item.get("risk")}{cite(item)}' for item in memo.get("risks") or []]
    lines += ["", "**The call changes if**", ""]
    lines += [f'- {c.get("condition")} Watch: {c.get("measure")}; trigger: {c.get("threshold")}; by {c.get("check_by")}.' for c in memo.get("change_conditions") or []]
    lines += ["", "## The three cases", "", "| Case | Odds | Earnings growth a year | Return a year over three years |", "|---|---|---|---|"]
    builds = {c.get("name"): c for c in (final.get("scenarios") or {}).get("cases") or []}
    for c in calc.get("cases") or []:
        lines.append(f'| {c["name"]} | {c["weight"] * 100:.0f}% | {_pct(c["earnings_growth"])} | {_pct(c["annual_return"])} |')
    lines += ["", f'Weighted return {_pct(calc.get("expected_annual_return"))} a year against {calc.get("required_return", 0) * 100:.1f}% required. '
              f'Earnings basis: {calc.get("earnings_basis")}, ${calc.get("earnings_per_share_used")} a share.', ""]
    for name, c in builds.items():
        b = c.get("build") or {}
        lines += [f'**{name}.** Revenue: {b.get("revenue")} Margin: {b.get("margin")} Shares: {b.get("share_count")} So: {b.get("how_this_gives_the_earnings_growth")}', ""]
    comp, cons = memo.get("competitors") or {}, memo.get("versus_consensus") or {}
    lines += ["## Competitors", "", f'{comp.get("summary")}{cite(comp)}', "", "## Against consensus", "",
              f'{cons.get("consensus_view")} {"Differs" if cons.get("differs") else "Does not differ"}: {cons.get("how")}{cite(cons)}', ""]
    if memo.get("single_source_claims"):
        lines += [f'Single-source items relied on: {", ".join(memo["single_source_claims"])}.', ""]
    lines += ["## Sources cited", ""]
    used = sorted(set(_citations(final.get("memo")) + _citations(final.get("scenarios"))))
    for cid in used:
        if cid in r["sources"]["notes"]:
            n = r["sources"]["notes"][cid]
            lines.append(f'- **{cid}** ({n["doc"].rsplit("-", 3)[0] if n["doc"].count("-") > 3 else n["doc"]}): "{n["quote"]}"')
        elif cid in r["sources"]["news"]:
            n = r["sources"]["news"][cid]
            lines.append(f'- **{cid}** ({n["corroboration"]}): {n["claim"]} ' + " ".join(f"<{u}>" for u in n["urls"]))
        else:
            lines.append(f"- **{cid}**: not found")
    return "\n".join(lines) + "\n"


def score() -> None:
    for cik, ticker in COMPANIES:
        path = MEMOS / f"{ticker}.json"
        if not path.exists():
            print(f"{ticker}: no memo")
            continue
        r = json.loads(path.read_text())
        c, cost = r["checks"], r["cost_usd"]
        print(f'{ticker}: {r["rating"]}, {(r["conviction"] or {}).get("level")} conviction, ${cost["total"]:.2f}, {r["seconds"]}s')
        print(f'  1 quotes     {"pass" if c["1_quotes"]["pass"] else "FAIL"}  checked {c["1_quotes"]["checked"]}, not found {len(c["1_quotes"]["not_found"])}')
        print(f'  2 figures    {"pass" if c["2_figures"]["pass"] else "FAIL"}  total {c["2_figures"]["total"]}, wrong {c["2_figures"]["wrong"]}, untraceable {c["2_figures"]["untraceable"]}')
        print(f'  3 sources    {"pass" if c["3_sources"]["pass"] else "FAIL"}  citations {c["3_sources"]["citations"]}, unknown {len(c["3_sources"]["unknown_ids"])}, '
              f'uncited {c["3_sources"]["reasons_or_risks_without_citation"]}, undeclared single-source {len(c["3_sources"]["single_source_claims_not_declared"])}')
        failed = [k for k, v in c["4_structure"].items() if k != "pass" and not v]
        print(f'  4 structure  {"pass" if c["4_structure"]["pass"] else "FAIL"}  {"missing: " + ", ".join(failed) if failed else "all parts present"}')
        print(f'  5 cost       {"pass" if cost["total"] <= COST_LIMIT_USD else "FAIL"}  reading ${cost["reading"]:.3f}, news ${cost["news"]:.3f}, roles ${cost["memo roles"]:.3f}')


if __name__ == "__main__":
    if sys.argv[1:] == ["score"]:
        score()
    elif sys.argv[1:2] == ["pro"]:   # python memo.py pro <ticker>... [--one]: the driver-first analyst
        SETUP, MEMOS, WIDE, PRO, NEWS_SETUP = "memo-drivers", LAB / "memos-v5", True, True, "memo-wide"
        variants = ("a",) if "--one" in sys.argv else ("c", "d") if "--second-pair" in sys.argv else ("a", "b")
        for pair in [c for c in COMPANIES if c[1] in sys.argv[2:]]:
            for r in run_pro(*pair, variants=variants):
                print(pair[1], r["variant"], r["rating"], (r["conviction"] or {}).get("level"), {k: v["pass"] for k, v in r["checks"].items()}, r["cost_usd"])
    elif sys.argv[1:2] == ["recheck"]:   # python memo.py recheck <setup> <folder> <ticker>...: checks again, no model call
        SETUP, MEMOS = sys.argv[2], LAB / sys.argv[3]
        if SETUP.startswith("memo-wide"):
            WIDE, NEWS_SETUP = True, SETUP
        for cik, ticker in [c for c in COMPANIES if c[1] in sys.argv[4:]]:
            before = providers.spent()
            record = json.loads((MEMOS / f"{ticker}.json").read_text())
            file, _ = company_file(cik, ticker)
            assert providers.spent() == before, "rechecking must not call a model"
            record["checks"] = checks(cik, record["final"], file, record["lead"])
            record["conviction"] = _conviction(record["final"], record["lead"], len(record["checks"]["2_figures"]["problems"]))
            (MEMOS / f"{ticker}.json").write_text(json.dumps(record, indent=1))
            print(ticker, {k: v["pass"] for k, v in record["checks"].items()}, record["conviction"]["level"], record["conviction"]["failed"])
    elif sys.argv[1:2] == ["rerun"]:   # python memo.py rerun <setup> <folder> <ticker>...
        SETUP, MEMOS = sys.argv[2], LAB / sys.argv[3]
        if SETUP.startswith("memo-wide"):
            WIDE, NEWS_SETUP = True, SETUP
        for pair in [c for c in COMPANIES if c[1] in sys.argv[4:]]:
            r = run(*pair)
            print(pair[1], r["rating"], (r["conviction"] or {}).get("level"), {k: v["pass"] for k, v in r["checks"].items()}, r["cost_usd"]["total"], r["figures_freshness"])
    else:
        with ThreadPoolExecutor(3) as pool:
            list(pool.map(lambda pair: run(*pair), COMPANIES))
        score()
        print(f"total spent ${providers.spent():.2f} of ${providers.budget():.2f}")
