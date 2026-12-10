"""Retain short issuer commentary from an exact annual or quarterly SEC report.

Design: docs/design/company-research.md
"""

import json
from pathlib import Path
import re
import tempfile

from .documents import _normalize_snapshot
from .research_api import ResearchError, filing_url, valid_filing_date, valid_iso_timestamp


_HEADING = {
    "10-Q": re.compile(r"(?im)^[ \t]*item[ \t]+2[. :\-]*\s*management['’]s discussion and analysis\b"),
    "10-K": re.compile(r"(?im)^[ \t]*item[ \t]+7[. :\-]*\s*management['’]s discussion and analysis\b"),
}
_NEXT = {
    "10-Q": re.compile(r"(?im)^[ \t]*item[ \t]+(?:3|4)[. :\-]*\s*(?:quantitative and qualitative|controls and procedures)\b"),
    "10-K": re.compile(r"(?im)^[ \t]*item[ \t]+(?:7a|8)[. :\-]*\s*(?:quantitative and qualitative|financial statements)\b"),
}
_TOPICS = {
    "revenue": r"net sales|(?:total |net )?revenues?",
    "operating_income": r"operating income|income from operations|operating loss",
}
_CHANGED = re.compile(r"\b(?:increas\w+|decreas\w+|grew|rose|fell|declin\w+|improv\w+|narrow\w+|widen\w+)\b", re.I)
_DRIVER = re.compile(r"\b(?:driven (?:in part )?by|attributable to|due to|as a result of|because of|reflecting)\b", re.I)
_WRONG_CONTEXT = re.compile(r"\b(?:expect\w*|anticipat\w*|may|could|will|would|guidance|nine months ended|six months ended)\b", re.I)
_REVENUE_EXPENSE = re.compile(r"\b(?:costs? of (?:total |net )?revenues?|cost of (?:net )?sales|revenue costs?)\b", re.I)
_QUARTER = re.compile(r"\b(?:(?:the )?three months|(?:first|second|third|fourth|current) quarter|q[1-4])\b", re.I)
_QUARTER_HEADING = re.compile(r"^\s*three months ended\s+[^\t]{1,90}\s+compared (?:with|to)\s+[^\t]{1,80}\s*$", re.I)
_RESULT_SUBJECT = re.compile(
    r"^(?:(?:total |net |subscription |subscription services )?revenues?|net sales|"
    r"(?:gaap )?(?:operating income|income from operations|operating loss))\b", re.I,
)
_RESULT_AMOUNT = re.compile(r"\b(?:was|were|increased|decreased|grew|rose|fell)\b[^.!?]{0,32}\$\s*[0-9]", re.I)
_PRIOR_CHANGE = re.compile(
    r"^the (?:increase|decrease|improvement|decline|growth)\s+"
    r"(?:(?:was|is)\s+)?(?:(?:primarily|largely|mainly|partly)\s+)?$", re.I,
)
_NON_GAAP = re.compile(r"\bnon[-‑ ]gaap\b", re.I)
_HEAD_MAX = 220_000
_CIK = re.compile(r"[0-9]{10}\Z", re.ASCII)
_ACCESSION = re.compile(r"[0-9]{10}-[0-9]{2}-[0-9]{6}\Z", re.ASCII)
_HASH = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
_SCHEMA = "sec-report-management-v1"
_PARSER = "sec-mda-quoted-reasons/1"
_LIMIT = 25


def _quarter_result_subject(sentence):
    subject = _RESULT_SUBJECT.match(sentence)
    if (not subject or not _RESULT_AMOUNT.search(sentence) or not _QUARTER.search(sentence)
            or _WRONG_CONTEXT.search(sentence) or _NON_GAAP.search(sentence)):
        return None
    return next((topic for topic, label in _TOPICS.items() if re.search(label, subject[0], re.I)), None)


def management_passages(text, form):
    """Return at most one exact, explicitly attributed passage per supported topic."""
    if form not in _HEADING:
        return []
    for heading in _HEADING[form].finditer(text):
        next_section = _NEXT[form].search(text, heading.end())
        if next_section is None or not 1400 <= next_section.start() - heading.end() <= _HEAD_MAX:
            continue
        section = text[heading.end():next_section.start()]
        notes = {}
        quarter_context = 0
        for line in section.splitlines():
            if _QUARTER_HEADING.fullmatch(line):
                quarter_context = 10
                continue
            if line.strip():
                quarter_context = max(0, quarter_context - 1)
            if "\t" in line or not 10 <= len(line.split()) <= 300 or not _DRIVER.search(line):
                continue
            previous_quarter_topic = None
            for sentence in re.split(r"(?<=[.!?])\s+(?=[A-Z“])", line.strip()):
                previous_topic = previous_quarter_topic
                previous_quarter_topic = _quarter_result_subject(sentence) if form == "10-Q" else None
                driver = _DRIVER.search(sentence)
                if driver is None or _WRONG_CONTEXT.search(sentence) or _NON_GAAP.search(sentence):
                    continue
                leading = sentence[:driver.start()]
                if not _CHANGED.search(leading):
                    continue
                words = list(re.finditer(r"\S+", sentence))
                after = sum(word.start() >= driver.end() for word in words)
                if len(words) < 10 or after < 4:
                    continue
                first = 0
                if sum(word.start() >= driver.end() for word in words[:_LIMIT]) < 4:
                    first = next(index for index, word in enumerate(words) if word.end() > driver.start())
                last = min(len(words), first + _LIMIT)
                excerpt = sentence[words[first].start():words[last - 1].end()]
                if len(excerpt) > 420:
                    continue
                for topic, label in _TOPICS.items():
                    if topic == "revenue" and _REVENUE_EXPENSE.search(leading):
                        continue
                    named = re.search(rf"\b(?:{label})\b", leading, re.I)
                    inherited = previous_topic == topic and (named or _PRIOR_CHANGE.match(leading))
                    if form == "10-Q" and not quarter_context and not _QUARTER.search(sentence) and not inherited:
                        continue
                    if topic not in notes and (named or inherited):
                        notes[topic] = {"topic": topic, "text": excerpt,
                                        "truncated": last < len(words), "leading_omitted": first > 0}
        if notes:
            return [notes[topic] for topic in _TOPICS if topic in notes]
    return []


class ListedReportContext:
    """Disk cache of short MD&A notes from 10-K and 10-Q reports, one JSON receipt per filing."""
    def __init__(self, cache_dir):
        # Rebuild legacy excerpts with the narrower revenue topic filter. The wire format is unchanged.
        self.directory = Path(cache_dir) / "report-management-v2"

    @staticmethod
    def supports(filing):
        """True if this filing's form has a known management-discussion heading."""
        return filing["form"] in _HEADING

    def _path(self, cik, filing):
        accession, form, filed, original = (filing[key] for key in ("accession", "form", "filed_at", "document_url"))
        if (not _CIK.fullmatch(cik) or int(cik) == 0 or not _ACCESSION.fullmatch(accession) or form not in _HEADING
                or not valid_filing_date(filed) or filing_url(cik, accession, original.rsplit("/", 1)[-1]) != original):
            raise ValueError("Use an exact original supported SEC statement filing.")
        return self.directory / f"{cik}-{accession}.json"

    def read(self, cik, filing, *, now):
        """Return the cached notes receipt for a filing, or None if absent or it fails any check.

        Receipts over 4 KB, from another parser version, for a different filing, or
        retrieved before filing or after `now` are ignored rather than raised.
        """
        try:
            with self._path(cik, filing).open("rb") as stream:
                raw = stream.read(4097)
            if len(raw) > 4096:
                return None
            receipt = json.loads(raw)
            retrieved = receipt["retrieved_at"]
            notes = receipt["notes"]
            if (receipt["schema_version"] != _SCHEMA or receipt["parser_version"] != _PARSER or receipt["cik"] != cik
                    or receipt["filing"] != filing or not _HASH.fullmatch(receipt["source_sha256"])
                    or not valid_iso_timestamp(retrieved) or not filing["filed_at"] <= retrieved[:10] or retrieved > now
                    or not isinstance(notes, list) or not 1 <= len(notes) <= len(_TOPICS)):
                return None
            topics = set()
            for note in notes:
                if (note["topic"] not in _TOPICS or note["topic"] in topics or type(note["truncated"]) is not bool
                        or type(note["leading_omitted"]) is not bool
                        or len(note["text"]) > 420 or not note["text"].isprintable()
                        or not 5 <= len(note["text"].split()) <= _LIMIT):
                    return None
                topics.add(note["topic"])
            return receipt
        except (ResearchError, OSError, ValueError, KeyError, AttributeError, TypeError, RecursionError):
            return None

    def acquire(self, cik, filing, documents, *, deadline=None):
        """Fetch the report, extract management notes and cache the receipt atomically.

        Returns None (and caches nothing) when no supported notes are found.
        """
        path = self._path(cik, filing)
        bounds = {} if deadline is None else {"deadline": deadline}
        response, retrieved = documents._acquire(filing["document_url"], published_at=filing["filed_at"], **bounds)
        if response.final_url != filing["document_url"] or not valid_iso_timestamp(retrieved) or retrieved[:10] < filing["filed_at"]:
            raise ValueError("The source did not bind to the selected report.")
        text, digest = _normalize_snapshot(response.body, response.content_type)
        notes = management_passages(text, filing["form"])
        if not notes:
            return None
        receipt = {"schema_version": _SCHEMA, "parser_version": _PARSER, "cik": cik, "filing": filing,
                   "retrieved_at": retrieved, "source_sha256": digest, "notes": notes}
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        stage = None
        try:
            with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as stream:
                stage = Path(stream.name)
                json.dump(receipt, stream, ensure_ascii=False, separators=(",", ":"))
            stage.replace(path)
        finally:
            if stage is not None:
                stage.unlink(missing_ok=True)
        return receipt
