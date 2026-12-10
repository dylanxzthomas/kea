"""Keep short, source-exact business passages from verified annual reports.

Design: docs/design/company-research.md
"""
import json
from pathlib import Path
import re
import tempfile

from .documents import _normalize_snapshot
from .research_api import ResearchError, filing_url, valid_filing_date, valid_iso_timestamp


_START = {
    "10-K": re.compile(r"(?im)^[ \t]*item[ \t]+1[. :\-]*\s*business\b"),
    "20-F": re.compile(r"(?im)^[ \t]*(?:b[. :\-]+business overview|item[ \t]+4[. :\-]*\s*information on the company)\b"),
}
_NEXT = {
    "10-K": re.compile(r"(?im)^[ \t]*item[ \t]+(?:1a|2)[. :\-]*\s*(?:risk factors|properties)\b"),
    "20-F": re.compile(r"(?im)^[ \t]*item[ \t]+5[. :\-]*\s*operating and financial review\b"),
}
_WITHHELD = re.compile(r"\b(?:table of contents|forward-looking statements|fiscal year ended|see also|item 1a)\b", re.I)
_COMPANY_ALIASES = re.compile(r"^[^()]{1,70}\(([^()]{1,170})\)[, ]*(.*)$")
_MONEY = re.compile(
    r"\b(?:derive\w*|generat\w*|earn\w*|consist\w*|primarily|substantially all)\b.{0,95}\b(?:revenue\w*|fees|subscriptions)\b"
    r"|\brevenue\w*\b.{0,95}\b(?:derived|generated|fees|subscriptions|sales of|consists)\b", re.I,
)
_CIK = re.compile(r"[0-9]{10}\Z", re.ASCII)
_ACCESSION = re.compile(r"[0-9]{10}-[0-9]{2}-[0-9]{6}\Z", re.ASCII)
_RAW_HASH = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
_MAX_WORDS = 25
_PARSER = "sec-business-passages/3"


def _lines(text, form):
    start = _START.get(form)
    if start is None:
        return []
    for candidate in start.finditer(text):
        following = _NEXT[form].search(text, candidate.end())
        if following is None or following.start() - candidate.end() < 900:
            continue
        stop = min(following.start(), candidate.end() + 120_000)
        section = text[candidate.end():stop]
        return [line.strip() for line in section.splitlines()
                if 10 <= len(line.split()) and not _WITHHELD.search(line) and any(ch.islower() for ch in line)]
    return []


def _excerpt(line):
    words = list(re.finditer(r"\S+", line))
    if len(words) <= _MAX_WORDS:
        return {"text": line, "truncated": False}
    return {"text": line[:words[_MAX_WORDS - 1].end()], "truncated": True}


def business_passages(text, form):
    """Extract a short business description and, if present, a revenue sentence with a dollar amount.

    Returns {'business': ..., 'revenue': ...} (revenue optional) or {} when the
    report's business section is not found.
    """
    lines = _lines(text, form)
    if not lines:
        return {}
    opening = lines[0]
    aliases = _COMPANY_ALIASES.fullmatch(opening)
    definitions = re.sub(r'''["'“”‘’]''', "", aliases[1].casefold()) if aliases is not None else ""
    if (aliases is not None and len(aliases[2].split()) >= 10
            and any(label in definitions for label in ("the company", "the firm", "registrant"))):
        opening = aliases[2]
    result = {"business": _excerpt(opening)}
    for line in lines[1:]:
        match = _MONEY.search(line)
        if match is None:
            continue
        sentence_start = line.rfind(". ", 0, match.start())
        targeted = line[sentence_start + 2:] if sentence_start >= 0 else line
        passage = _excerpt(targeted)
        if _MONEY.search(passage["text"]):
            result["revenue"] = passage
            break
    return result


class ListedBusinessSources:
    """Disk cache of business passages from original annual reports, one JSON file per filing."""
    def __init__(self, directory):
        self._directory = Path(directory) / "business-reports"

    def _path(self, cik, report):
        accession = report["accession"]
        if (_CIK.fullmatch(cik) is None or int(cik) == 0 or _ACCESSION.fullmatch(accession) is None
                or report["form"] not in _START or not valid_filing_date(report["filed_at"])
                or filing_url(cik, accession, report["document_url"].rsplit("/", 1)[-1]) != report["document_url"]):
            raise ValueError("Use an original issuer-bound annual report.")
        return self._directory / f"{cik}-{accession}.json"

    def read(self, cik, report, *, now):
        """Return the cached passages for a report, or None if absent or it fails any check."""
        try:
            path = self._path(cik, report)
            with path.open("rb") as stream:
                raw = stream.read(4_097)
            if len(raw) > 4_096:
                return None
            record = json.loads(raw)
            obtained = record["retrieved_at"]
            passages = record["passages"]
            if (record["schema_version"] != "sec-business-passages-v1" or record["parser_version"] != _PARSER
                    or record["cik"] != cik or record["report"] != report
                    or not _RAW_HASH.fullmatch(record["source_sha256"]) or not valid_iso_timestamp(obtained)
                    or not report["filed_at"] <= obtained[:10] or obtained > now
                    or not isinstance(passages, dict) or not passages or not set(passages) <= {"business", "revenue"}):
                return None
            for value in passages.values():
                if (not isinstance(value, dict) or type(value.get("truncated")) is not bool
                        or not isinstance(value.get("text"), str) or not value["text"].isprintable()
                        or not 1 <= len(value["text"].split()) <= _MAX_WORDS):
                    return None
            return record
        except (ResearchError, OSError, ValueError, KeyError, TypeError, RecursionError):
            return None

    def acquire(self, cik, report, documents):
        """Fetch an annual report, extract business passages and cache them atomically; None if none found."""
        path = self._path(cik, report)
        reply, retrieved_at = documents._acquire(report["document_url"], published_at=report["filed_at"])
        text, digest = _normalize_snapshot(reply.body, reply.content_type)
        passages = business_passages(text, report["form"])
        if not passages:
            return None
        record = {"schema_version": "sec-business-passages-v1", "parser_version": _PARSER, "cik": cik, "report": report,
                  "retrieved_at": retrieved_at, "source_sha256": digest, "passages": passages}
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        stage = None
        try:
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as stream:
                stage = Path(stream.name)
                json.dump(record, stream, ensure_ascii=False, separators=(",", ":"))
            stage.replace(path)
        finally:
            if stage is not None:
                stage.unlink(missing_ok=True)
        return record
