"""Ported from analyst-lab/documents.py (November 2026) for the backend analyst job.

Fetch a company's primary documents once and keep them as plain text.

  python documents.py 0001045810 NVDA

Stores, under docs/<cik>/, the latest annual report (10-K), the latest
quarterly report (10-Q), the latest results release (8-K item 2.02, exhibit
99) and the latest earnings call transcript. Each is stored by its SEC
accession number, so a document is fetched once and never again.

SEC requests carry SEC_USER_AGENT and go only to sec.gov. The transcript
comes from Alpha Vantage; its key is never written to disk or printed.
Document text is private test material and is git-ignored.

Design: docs/design/analyst.md
"""
from __future__ import annotations

import gzip
import json
import os
import re
import sys
import time
from html import unescape
from pathlib import Path
from urllib import error, parse, request

from . import providers  # the backend shim; keys come from KEA_ANALYST_ENV

from .paths import LAB, ASSETS
DOCS = LAB / "docs"
CHUNK_CHARS = 240_000   # about 60,000 tokens, well under the reader's 100,000-token price step
_BLOCK = re.compile(r"</?(p|div|tr|br|li|h[1-6]|table|title)\b[^>]*>", re.I)
_CELL = re.compile(r"</?(td|th)\b[^>]*>", re.I)


class DocumentError(RuntimeError):
    """A document could not be fetched: SEC_USER_AGENT missing or a non-SEC host for the SEC header."""

    pass


def _sec_get(url: str) -> bytes:
    agent = os.environ.get("SEC_USER_AGENT", "").strip()
    if "@" not in agent:
        raise DocumentError("SEC_USER_AGENT (a name and a contact email) is needed in analyst-lab/.env.")
    if parse.urlparse(url).hostname not in ("www.sec.gov", "data.sec.gov"):
        raise DocumentError("The SEC contact header is sent only to sec.gov.")
    req = request.Request(url, headers={"User-Agent": agent, "Accept-Encoding": "gzip"})
    time.sleep(0.3)   # the SEC asks for no more than ten requests a second
    with request.urlopen(req, timeout=60) as resp:
        body = resp.read()
        return gzip.decompress(body) if resp.headers.get("Content-Encoding") == "gzip" else body


def html_to_text(html: str) -> str:
    """Visible text with paragraph breaks kept, so quotes can be found again."""
    html = re.sub(r"(?is)<(script|style|ix:header)[^>]*>.*?</\1>", " ", html)
    html = _BLOCK.sub("\n", html)
    html = _CELL.sub(" ", html)
    text = unescape(re.sub(r"<[^>]+>", "", html)).replace("\xa0", " ")
    lines = [re.sub(r"[ \t]+", " ", line).strip() for line in text.splitlines()]
    return "\n".join(line for line in lines if line)


def chunks(text: str) -> list[str]:
    """Split at paragraph breaks into pieces of at most CHUNK_CHARS."""
    out, current, size = [], [], 0
    for line in text.split("\n"):
        if size + len(line) + 1 > CHUNK_CHARS and current:
            out.append("\n".join(current))
            current, size = [], 0
        current.append(line)
        size += len(line) + 1
    if current:
        out.append("\n".join(current))
    return out


def _store(cik: str, doc_id: str, meta: dict, text: str) -> dict:
    folder = DOCS / cik
    folder.mkdir(parents=True, exist_ok=True)
    meta = {**meta, "doc_id": doc_id, "characters": len(text), "approx_tokens": len(text) // 4}
    (folder / f"{doc_id}.txt").write_text(text)
    (folder / f"{doc_id}.json").write_text(json.dumps(meta, indent=1))
    return meta


def _stored(cik: str, doc_id: str) -> dict | None:
    path = DOCS / cik / f"{doc_id}.json"
    return json.loads(path.read_text()) if path.exists() else None


def text_of(cik: str, doc_id: str) -> str:
    """The stored plain text of one fetched document."""
    return (DOCS / cik / f"{doc_id}.txt").read_text()


def _latest(recent: dict, wanted) -> dict | None:
    for i, form in enumerate(recent["form"]):
        row = {key: recent[key][i] for key in ("form", "accessionNumber", "filingDate", "reportDate", "primaryDocument", "items")}
        if wanted(row):
            return row
    return None


def fetch_filings(cik: str) -> list[dict]:
    """Fetch (or reuse by accession) the latest 10-K, 10-Q and 8-K item 2.02 results release; returns their metadata.

    For the release, up to three non-index exhibit pages are read and joined; the cover page is used
    only when there is no exhibit.
    """
    recent = json.loads(_sec_get(f"https://data.sec.gov/submissions/CIK{cik}.json"))["filings"]["recent"]
    picks = {
        "annual-report": _latest(recent, lambda r: r["form"] == "10-K"),
        "quarterly-report": _latest(recent, lambda r: r["form"] == "10-Q"),
        "results-release": _latest(recent, lambda r: r["form"] == "8-K" and "2.02" in (r["items"] or "")),
    }
    out = []
    for kind, row in picks.items():
        if not row:
            continue
        accession = row["accessionNumber"]
        doc_id = f"{kind}-{accession}"
        meta = _stored(cik, doc_id)
        if meta:
            out.append(meta)
            continue
        base = f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace('-', '')}"
        if kind == "results-release":
            # The release itself is exhibit 99 of the 8-K, not the cover page.
            index = json.loads(_sec_get(base + "/index.json"))["directory"]["item"]
            names = [item["name"] for item in index if item["name"].lower().endswith((".htm", ".html"))]
            exhibits = [n for n in names if n != row["primaryDocument"] and "index" not in n.lower()]
            parts = [html_to_text(_sec_get(f"{base}/{name}").decode("utf-8", "replace")) for name in (exhibits or [row["primaryDocument"]])[:3]]
            text, source = "\n\n".join(parts), f"{base}/{(exhibits or [row['primaryDocument']])[0]}"
        else:
            source = f"{base}/{row['primaryDocument']}"
            text = html_to_text(_sec_get(source).decode("utf-8", "replace"))
        out.append(_store(cik, doc_id, {"kind": kind, "form": row["form"], "filed": row["filingDate"],
                                        "period": row["reportDate"], "source": source, "publisher": "SEC"}, text))
    return out


def fetch_transcript(cik: str, ticker: str, period_end: str) -> dict | None:
    """Latest earnings call from Alpha Vantage. Tries the quarter labels the
    period could carry, since vendors differ on fiscal against calendar."""
    key = os.environ.get("ALPHAVANTAGE_API_KEY", "").strip()
    if not key:
        return None
    # Vendors label calls by fiscal quarter, which can run a year ahead of the
    # calendar. Try the newest possible labels first and keep the first that exists.
    year = int(period_end[:4])
    labels = [f"{y}Q{q}" for y in (year + 1, year) for q in (4, 3, 2, 1)]
    for label in dict.fromkeys(labels):
        doc_id = f"earnings-call-{ticker}-{label}"
        meta = _stored(cik, doc_id)
        if meta:
            return meta
        query = parse.urlencode({"function": "EARNINGS_CALL_TRANSCRIPT", "symbol": ticker, "quarter": label, "apikey": key})
        try:
            with request.urlopen("https://www.alphavantage.co/query?" + query, timeout=60) as resp:
                data = json.loads(resp.read())
        except (error.URLError, ValueError):
            continue
        time.sleep(1.2)
        turns = data.get("transcript") or []
        if not turns:
            continue
        text = "\n".join(f'{t.get("speaker", "?")} ({t.get("title", "")}): {t.get("content", "")}' for t in turns)
        return _store(cik, doc_id, {"kind": "earnings-call", "form": "transcript", "filed": None, "period": label,
                                    "source": "Alpha Vantage EARNINGS_CALL_TRANSCRIPT", "publisher": "Alpha Vantage"}, text)
    return None


def fetch_all(cik: str, ticker: str) -> list[dict]:
    """The filings plus, when found, the earnings call for the latest non-annual period."""
    docs = fetch_filings(cik)
    latest_period = max((d["period"] for d in docs if d["kind"] != "annual-report" and d.get("period")), default=None)
    if latest_period:
        call = fetch_transcript(cik, ticker, latest_period)
        if call:
            docs.append(call)
    return docs


if __name__ == "__main__":
    for doc in fetch_all(sys.argv[1], sys.argv[2]):
        print(f'{doc["kind"]:17} {str(doc.get("period")):11} {doc["approx_tokens"]:>8,} tokens  {doc["doc_id"]}')
