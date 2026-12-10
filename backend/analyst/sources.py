"""Source checks for a researched memo. Pure functions: no model calls, no
network, no storage.

Three rules, each decided by code:

1. A note taken from a document is kept only if its quote appears word for
   word in that document.
2. A news source counts only if the search actually returned that page. An
   item reported by two or more different sites is "corroborated"; otherwise
   it is "single source".
3. A published memo may cite only ids that exist, must cite every reason and
   risk, must declare any claim that rests on single-source news alone, and
   must contain every required part.

Tested on three companies; results in docs/ANALYST-BUILD-PLAN.md.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import re
from urllib.parse import urlparse

from .figures import check_figures

MIN_QUOTE_CHARACTERS = 20
CORROBORATED, SINGLE, UNSOURCED = "corroborated", "single source", "no source"
_FOLD = str.maketrans({"‘": "'", "’": "'", "“": '"', "”": '"', "–": "-", "—": "-", "\xa0": " "})
_QUOTED = re.compile(r'[“"]([^”"]{30,})[”"]')
_DATE = re.compile(r"\d{4}-\d{2}-\d{2}$")


def fold(text: str) -> str:
    """Lower case, straight quotes and single spaces, so layout does not hide a real quote."""
    return re.sub(r"\s+", " ", str(text).translate(_FOLD)).strip().lower()


def quote_found(quote: str, folded_document: str) -> bool:
    """True when the quote appears in a document already passed through fold()."""
    quote = fold(quote).strip("\"' .")
    return len(quote) >= MIN_QUOTE_CHARACTERS and quote in folded_document


def verify_notes(notes: list, document_text: str) -> dict:
    """Keep the notes whose quote is in the document; count the rest."""
    folded = fold(document_text)
    kept = [n for n in notes or [] if isinstance(n, dict) and quote_found(n.get("quote", ""), folded)]
    return {"kept": kept, "dropped": len(notes or []) - len(kept)}


def site_of(url: str) -> str:
    """The site a page belongs to, so two pages on one site count once."""
    host = (urlparse(str(url)).hostname or "").lower()
    parts = host.split(".")
    return ".".join(parts[-2:]) if len(parts) >= 2 else host


def _page(url: str) -> str:
    return str(url).split("#")[0].rstrip("/")


def label_sources(sources: list, returned_urls) -> dict:
    """Drop sources the search never returned, then label what is left."""
    returned = {_page(u) for u in returned_urls}
    kept = [{**s, "site": site_of(s["url"])} for s in sources or []
            if isinstance(s, dict) and _page(s.get("url", "")) in returned]
    sites = {s["site"] for s in kept}
    label = CORROBORATED if len(sites) >= 2 else SINGLE if sites else UNSOURCED
    return {"sources": kept, "corroboration": label, "dropped": len(sources or []) - len(kept)}


def _strings(node) -> list:
    if isinstance(node, str):
        return [node]
    if isinstance(node, dict):
        return [s for value in node.values() for s in _strings(value)]
    if isinstance(node, list):
        return [s for value in node for s in _strings(value)]
    return []


def citations_in(node) -> list:
    """Every id listed under a "citations" key anywhere in the node."""
    out = []
    if isinstance(node, dict):
        for key, value in node.items():
            out += [str(v) for v in value] if key == "citations" and isinstance(value, list) else citations_in(value)
    elif isinstance(node, list):
        for value in node:
            out += citations_in(value)
    return out


def check_memo(final: dict, *, notes: dict, news: dict, documents: dict, evidence: dict,
               tables: tuple[tuple[str, str], ...]) -> dict:
    """Decide the four conditions a memo must meet before it is stored.

    `notes` maps note id to {"doc": document id, "quote": ...}.
    `news` maps news id to {"corroboration": ...}.
    `documents` maps document id to its full text.
    `evidence` and `tables` are passed to the figure checker.
    """
    memo = final.get("memo") or {}
    scenarios = final.get("scenarios") or {}
    folded = {doc_id: fold(text) for doc_id, text in documents.items()}

    # Quotes: the ones declared, plus any passage of six or more words inside
    # quotation marks anywhere in the published text.
    quotes = [(q.get("note_id"), str(q.get("quote", ""))) for q in memo.get("quotes_used") or [] if isinstance(q, dict)]
    for text in _strings(memo) + _strings(scenarios):
        quotes += [(None, passage) for passage in _QUOTED.findall(text) if len(passage.split()) >= 6]
    not_found = []
    for note_id, quote in quotes:
        doc = (notes.get(note_id) or {}).get("doc")
        pool = [folded[doc]] if doc in folded else list(folded.values())
        if not any(quote_found(quote, text) for text in pool):
            not_found.append({"note_id": note_id, "quote": quote})

    figures = check_figures(final.get("figures_cited"), evidence, tables)

    cited = citations_in(memo) + citations_in(scenarios)
    unknown = sorted({c for c in cited if c not in notes and c not in news})
    uncited = sum(1 for key in ("reasons", "risks") for item in memo.get(key) or []
                  if not (isinstance(item, dict) and item.get("citations")))
    declared = set(memo.get("single_source_claims") or [])
    undeclared = []
    holders = (memo.get("reasons") or []) + (memo.get("risks") or []) + [memo.get("competitors") or {}, memo.get("versus_consensus") or {}]
    for holder in holders:
        ids = [c for c in (holder.get("citations") or []) if c in notes or c in news] if isinstance(holder, dict) else []
        only_weak_news = ids and all(c in news and news[c].get("corroboration") != CORROBORATED for c in ids)
        if only_weak_news and not all(c in declared for c in ids):
            undeclared.append(ids)

    cases = scenarios.get("cases") or []
    dated = [c for c in memo.get("change_conditions") or [] if isinstance(c, dict)
             and _DATE.match(str(c.get("check_by", ""))) and c.get("measure") and c.get("threshold")]
    consensus = memo.get("versus_consensus") or {}
    structure = {
        "what the price assumes": bool(memo.get("what_the_price_assumes")),
        "one to three reasons": 1 <= len(memo.get("reasons") or []) <= 3,
        "at least one risk": bool(memo.get("risks")),
        "three dated change conditions": len(dated) >= 3,
        "competitors": bool((memo.get("competitors") or {}).get("summary")),
        "versus consensus": isinstance(consensus.get("differs"), bool) and bool(consensus.get("how")),
        "three cases, each with a build": len(cases) == 3 and all(
            isinstance(c.get("build"), dict) and all(c["build"].get(k) for k in ("revenue", "margin", "how_this_gives_the_earnings_growth"))
            for c in cases),
    }
    result = {
        "quotes": {"checked": len(quotes), "not_found": not_found, "pass": not not_found},
        "figures": {**figures["counts"], "total": figures["total"], "problems": figures["problems"],
                    "pass": figures["counts"]["wrong"] == 0 and figures["counts"]["untraceable"] == 0},
        "sources": {"citations": len(cited), "unknown_ids": unknown, "reasons_or_risks_without_citation": uncited,
                    "single_source_claims_not_declared": undeclared, "pass": not unknown and not uncited and not undeclared},
        "structure": {**structure, "pass": all(structure.values())},
    }
    result["pass"] = all(result[key]["pass"] for key in ("quotes", "figures", "sources", "structure"))
    return result
