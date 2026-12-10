"""Ported from analyst-lab/reader.py (November 2026) for the backend analyst job.

Read each stored document once into notes, and keep only notes whose quote
is found word for word in the document.

  python reader.py 0001045810            # read with the cheapest model
  python reader.py 0001045810 sonnet     # reading comparison, stored separately

Notes are stored under notes/<cik>/<doc_id>.<model>.json and never redone.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import json
import re
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from . import documents
from . import providers

from .paths import LAB, ASSETS
NOTES = LAB / "notes"
SHORT = {"annual-report": "AR", "quarterly-report": "QR", "results-release": "RR", "earnings-call": "EC"}

READER = """You are a research assistant reading one document about a U.S. listed company for an equity analyst. Extract what an analyst needs to judge the business and its future, as notes.

Cover whatever the document contains of: what the company sells and to whom; revenue by segment, product, customer type or region; what is driving growth or decline; customer concentration; competitors and competitive position; pricing, costs and margins; guidance and outlook, with the exact numbers; capital spending, buybacks, dividends and debt; commitments, guarantees, leases and other obligations; investments in other companies; receivables and inventory; legal, regulatory and tax matters; management changes; accounting changes; and risks that are specific to this company or newly stated. In an earnings call, capture what management said about demand, supply, pricing and the outlook, and the concerns analysts raised in questions.

Rules:
- Each note has a "quote": a passage copied word for word from the document, 8 to 45 words, that supports the note. Copy it exactly, including numbers. Code checks every quote against the document and discards any note whose quote is not found.
- "point" is one plain sentence in your own words saying what the passage establishes.
- Prefer specific facts and numbers to general statements. Skip boilerplate, definitions and generic risk language that would apply to any company.
- Give as many notes as the document supports, up to 60.
- Reply with one JSON object and nothing else: {"notes": [{"topic": "short label", "point": "...", "quote": "..."}]}
"""

_FOLD = str.maketrans({"‘": "'", "’": "'", "“": '"', "”": '"', "–": "-", "—": "-", "\xa0": " "})


def fold(text: str) -> str:
    """Lower case, straight quotes and single spaces, so layout differences do not hide a real quote."""
    return re.sub(r"\s+", " ", text.translate(_FOLD)).strip().lower()


def quote_found(quote: str, folded_document: str) -> bool:
    """True when the folded quote (outer quotes, spaces and periods stripped) is at least 20 characters
    and appears in the already-folded document."""
    quote = fold(quote).strip('"\' .')
    return len(quote) >= 20 and quote in folded_document


def read_document(cik: str, meta: dict, model: str = "haiku", setup: str = "memo-v1") -> dict:
    """Read one stored document chunk by chunk into notes, keeping a note only when its quote is found
    word for word; notes get ids like '<short>-<n>'. Cached per CIK, document and model (not per setup)."""
    path = NOTES / cik / f'{meta["doc_id"]}.{model}.json'
    if path.exists():
        return json.loads(path.read_text())
    text = documents.text_of(cik, meta["doc_id"])
    folded = fold(text)
    kept, dropped = [], 0
    # The wider set (wide.py) gives each document its own id prefix, note cap and reading focus.
    short = meta.get("short") or SHORT[meta["kind"]]
    prompt = READER.replace("up to 60.", f'up to {meta.get("cap") or 60}.')
    if meta.get("focus"):
        prompt += "\nWHY THIS DOCUMENT IS BEING READ. " + meta["focus"] + "\n"
    about = f', about {meta["about"]}' if meta.get("about") else ""
    for index, chunk in enumerate(documents.chunks(text)):
        task = f'DOCUMENT: {meta["kind"]}{about}, period {meta.get("period")}, part {index + 1}\n\n{chunk}'
        tag = {"setup": setup, "cik": cik, "repeat": 1, "role": f'read:{short}:{index + 1}', "attempt": 1}
        reply = providers.call(model, prompt, task, tag=tag, effort="low", max_tokens=16000)
        try:
            notes = providers.parse_json(reply).get("notes") or []
        except ValueError:
            notes = []
        for note in notes:
            if isinstance(note, dict) and quote_found(str(note.get("quote", "")), folded):
                kept.append({"topic": note.get("topic"), "point": note.get("point"), "quote": note["quote"]})
            else:
                dropped += 1
    for number, note in enumerate(kept, 1):
        note["id"] = f'{short}-{number}'
        note["doc"] = meta["doc_id"]
    result = {"doc_id": meta["doc_id"], "kind": meta["kind"], "model": model, "notes": kept,
              "quotes_not_found_and_dropped": dropped}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result, indent=1))
    return result


def read_all(cik: str, docs: list[dict], model: str = "haiku", setup: str = "memo-v1") -> list[dict]:
    """read_document for every document, four at a time, in input order."""
    with ThreadPoolExecutor(4) as pool:
        return list(pool.map(lambda meta: read_document(cik, meta, model, setup), docs))


if __name__ == "__main__":
    cik = sys.argv[1]
    model = sys.argv[2] if len(sys.argv) > 2 else "haiku"
    docs = [json.loads(p.read_text()) for p in sorted((documents.DOCS / cik).glob("*.json"))]
    for r in read_all(cik, docs, model, "memo-v1" if model == "haiku" else "memo-v1-readcheck"):
        print(f'{r["kind"]:17} kept {len(r["notes"]):3}  dropped {r["quotes_not_found_and_dropped"]}')
