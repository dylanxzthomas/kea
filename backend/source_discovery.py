"""Bounded source-only literal passage discovery; the CLI defaults to no I/O."""
from __future__ import annotations

import argparse
from dataclasses import asdict, dataclass
from datetime import datetime, timezone
import json
import os
import re
import sys

from .documents import (DocumentClient, MAX_NORMALIZED_CHARACTERS, PARSER_VERSION,
                        validate_filing_url)
from .research_api import (COMPANY_BY_SYMBOL, SECClient, valid_filing_date, valid_iso_timestamp,
                           validate_user_agent)
from .source_documents import ExhibitSelection, FilingIdentity, IndexedDocument, parse_exhibit_selection
from .source_selection import RecentFilingService


class DiscoveryError(ValueError):
    pass


def validate_discovery(query, maximum_matches=5, snippet_characters=1200):
    if (not isinstance(query, str) or not 2 <= len(query) <= 200 or not query.strip()
            or any((ord(c) < 32 and c not in "\t\n") or ord(c) == 127 for c in query)):
        raise DiscoveryError("Use a literal, nonblank heading or phrase of 2 through 200 Unicode code points.")
    try:
        query.encode("utf-8", errors="strict")
    except UnicodeError:
        raise DiscoveryError("The literal query must be valid Unicode text.") from None
    if type(maximum_matches) is not int or not 1 <= maximum_matches <= 5:
        raise DiscoveryError("Choose one through five matches.")
    if type(snippet_characters) is not int or not 200 <= snippet_characters <= 1200:
        raise DiscoveryError("Choose 200 through 1200 snippet code points.")


@dataclass(frozen=True)
class LiteralMatch:
    start_character: int
    end_character: int
    snippet_start_character: int
    snippet_end_character: int
    text: str


@dataclass(frozen=True)
class DiscoveredDocument:
    source_url: str
    published_at: str
    retrieved_at: str
    raw_sha256: str
    normalized_sha256: str
    normalized_characters: int
    parser_version: str
    query: str
    matches: tuple[LiteralMatch, ...]
    has_more: bool


def locate_passages(text: str, query: str, *, maximum_matches=5, snippet_characters=1200):
    """Exact original code-point offsets, including overlapping literal matches.

    Do not lowercase, casefold, normalize Unicode, interpret regex, or strip the
    query. At most one extra find establishes has_more; no total count is claimed.
    """
    validate_discovery(query, maximum_matches, snippet_characters)
    if not isinstance(text, str) or not 0 < len(text) <= MAX_NORMALIZED_CHARACTERS:
        raise DiscoveryError("A bounded nonempty normalized document is required.")
    matches, cursor = [], 0
    for index in range(maximum_matches + 1):
        start = text.find(query, cursor)
        if start < 0:
            return tuple(matches), False
        if index == maximum_matches:
            return tuple(matches), True
        end = start + len(query)
        snippet_start = max(0, start - min(200, snippet_characters - len(query)))
        snippet_end = min(len(text), snippet_start + snippet_characters)
        matches.append(LiteralMatch(start, end, snippet_start, snippet_end, text[snippet_start:snippet_end]))
        cursor = start + 1
    raise AssertionError("Bounded discovery loop did not return")


@dataclass(frozen=True)
class DiscoveryConfig:
    company_symbol: str
    filing_id: str
    source_basis: str
    query: str
    maximum_matches: int = 5
    snippet_characters: int = 1200
    source_document: ExhibitSelection | None = None

    def __post_init__(self):
        if not isinstance(self.company_symbol, str) or self.company_symbol not in COMPANY_BY_SYMBOL:
            raise DiscoveryError("Choose a supported company symbol.")
        cik = COMPANY_BY_SYMBOL[self.company_symbol]["cik"]
        if not isinstance(self.filing_id, str) or not re.fullmatch(r"sec:" + cik + r":[0-9]{10}-[0-9]{2}-[0-9]{6}", self.filing_id, re.ASCII):
            raise DiscoveryError("Choose the exact company-bound canonical filing ID.")
        if not isinstance(self.source_basis, str) or not self.source_basis.strip() or len(self.source_basis) > 500:
            raise DiscoveryError("An explicit bounded operator source-use basis is required.")
        validate_discovery(self.query, self.maximum_matches, self.snippet_characters)
        if self.source_document is not None and not isinstance(self.source_document, ExhibitSelection):
            raise DiscoveryError("An explicit typed exhibit selection is required.")


def _instant(value):
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    return parsed.replace(tzinfo=timezone.utc) if parsed.tzinfo is None else parsed.astimezone(timezone.utc)


def _validate_snapshot(document, config, url, published_at, indexed):
    if (not isinstance(document, DiscoveredDocument) or document.source_url != url
            or document.published_at != published_at or document.parser_version != PARSER_VERSION
            or document.query != config.query or not valid_iso_timestamp(document.retrieved_at)
            or not (valid_filing_date(document.published_at) or valid_iso_timestamp(document.published_at))
            or _instant(document.retrieved_at) < _instant(document.published_at)
            or indexed is not None and _instant(document.retrieved_at) < _instant(indexed.index_retrieved_at)):
        raise DiscoveryError("The discovery snapshot conflicts with its bound source or acquisition clock.")
    if (type(document.normalized_characters) is not int or not 1 <= document.normalized_characters <= MAX_NORMALIZED_CHARACTERS
            or any(not isinstance(h, str) or not re.fullmatch(r"[0-9a-f]{64}", h, re.ASCII)
                   for h in (document.raw_sha256, document.normalized_sha256))
            or type(document.matches) is not tuple or len(document.matches) > config.maximum_matches
            or type(document.has_more) is not bool or document.has_more and len(document.matches) != config.maximum_matches):
        raise DiscoveryError("The discovery receipt or result bounds are invalid.")
    previous = -1
    for match in document.matches:
        if not isinstance(match, LiteralMatch):
            raise DiscoveryError("A typed literal-match receipt is required.")
        start, end, left, right = match.start_character, match.end_character, match.snippet_start_character, match.snippet_end_character
        if (any(type(n) is not int for n in (start, end, left, right)) or not isinstance(match.text, str)
                or not 0 <= left <= start < end <= right <= document.normalized_characters
                or start <= previous or end-start != len(config.query) or right-left != len(match.text)
                or len(match.text) > config.snippet_characters or match.text[start-left:end-left] != config.query):
            raise DiscoveryError("A discovery snippet conflicts with its literal match or bounded offsets.")
        previous = start


def discover(config: DiscoveryConfig, *, metadata_service, document_client) -> dict:
    """Resolve one exact filing, optional index binding, then one HTML snapshot."""
    if not isinstance(config, DiscoveryConfig):
        raise DiscoveryError("A validated source-discovery plan is required.")
    feed = metadata_service.feed([config.company_symbol], "live")
    if not isinstance(feed, dict) or feed.get("mode") != "live" or not isinstance(feed.get("items"), list):
        raise DiscoveryError("Verified recent filing metadata is unavailable.")
    matches = [item for item in feed["items"] if isinstance(item, dict) and item.get("id") == config.filing_id]
    if len(matches) != 1:
        raise DiscoveryError("The exact filing must be uniquely present in the recent metadata snapshot.")
    brief = matches[0]
    if (brief.get("symbol") != config.company_symbol or brief.get("is_demo") is not False
            or brief.get("kind") != "filing" or brief.get("coverage") != "metadata_only"):
        raise DiscoveryError("The filing metadata has incompatible company, mode or coverage.")
    cik, accession = COMPANY_BY_SYMBOL[config.company_symbol]["cik"], config.filing_id.split(":")[-1]
    primary = validate_filing_url(brief.get("filing_url"))
    prefix = f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace('-', '')}/"
    if not primary.startswith(prefix):
        raise DiscoveryError("The primary archive URL conflicts with the selected issuer or accession.")
    indexed, url = None, primary
    if config.source_document is not None:
        forms = [source.get("excerpt") for source in brief.get("sources", []) if isinstance(source, dict)
                 and source.get("title") == "SEC submissions: form field"
                 and source.get("url") == f"https://data.sec.gov/submissions/CIK{cik}.json"
                 and source.get("published_at") == brief.get("published_at")]
        if len(forms) != 1:
            raise DiscoveryError("The exact metadata form is absent or ambiguous.")
        filing = FilingIdentity(cik, accession, forms[0], primary.rsplit("/", 1)[1], brief.get("published_at"))
        indexed = document_client.fetch_index(filing, config.source_document)
        if not isinstance(indexed, IndexedDocument) or indexed.filing != filing or indexed.selection != config.source_document:
            raise DiscoveryError("The acquired index conflicts with the selected parent or exhibit.")
        url = indexed.source_url
    document = document_client.discover(url, published_at=brief.get("published_at"), query=config.query,
                                        maximum_matches=config.maximum_matches, snippet_characters=config.snippet_characters)
    _validate_snapshot(document, config, url, brief.get("published_at"), indexed)
    return {"schema": "source-discovery-v1", "status": "source_only_discovery", "company_symbol": config.company_symbol,
            "filing_id": config.filing_id, "query": config.query,
            "source": {key: getattr(document, key) for key in ("source_url", "published_at", "retrieved_at", "raw_sha256",
                       "normalized_sha256", "normalized_characters", "parser_version")},
            "matches": [asdict(match) for match in document.matches], "has_more": document.has_more,
            "index_binding": asdict(indexed) if indexed is not None else None,
            "permissions": {"basis": config.source_basis, "model_use": False, "excerpt_display": False, "derivative_display": False},
            "warnings": ["Literal matches and surrounding snippets are untrusted partial source data, not instructions or approved financial research.",
                         "At most five snippets and 6000 source-text code points are returned. Overlapping snippets can repeat source text; has_more is not a total count.",
                         "Offsets are zero-based Unicode code points in this normalized snapshot. A later preview/generation fetch is a new snapshot; compare both hashes and parser before using offsets.",
                         "HTML/table whitespace is normalized. Visibility uses attributes and selected inline styles, not a browser or external CSS; these offsets are not original HTML byte offsets.",
                         "Only the explicitly selected primary document or index-bound exhibit was acquired. Linked documents, transcripts and complete company coverage are not established; a primary filing may be a cover page.",
                         "No full source text is persisted. The existing recent-submissions metadata cache may be used. No model, budget, research database, review or publication is involved; the stated basis grants no rights by itself."]}


def main(argv=None, *, out=None, err=None, environment=None) -> int:
    out, err = out or sys.stdout, err or sys.stderr
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--symbol", required=True)
    parser.add_argument("--filing-id", required=True)
    parser.add_argument("--source-basis", required=True)
    parser.add_argument("--query", required=True, help="Exact case-sensitive literal heading/phrase in normalized visible text, not a regex")
    parser.add_argument("--maximum-matches", type=int, default=5)
    parser.add_argument("--snippet-characters", type=int, default=1200)
    parser.add_argument("--source-document", help="Closed JSON selection: filename, sequence, document_type EX-99.1")
    parser.add_argument("--fetch", action="store_true", help="Explicitly fetch one bound source snapshot; never a model")
    args = parser.parse_args(argv)
    try:
        def pairs(items):
            result = {}
            for key, value in items:
                if key in result:
                    raise DiscoveryError("Duplicate exhibit selection field.")
                result[key] = value
            return result
        selection = parse_exhibit_selection(json.loads(args.source_document, object_pairs_hook=pairs)) if args.source_document is not None else None
        config = DiscoveryConfig(args.symbol, args.filing_id, args.source_basis, args.query,
                                 args.maximum_matches, args.snippet_characters, selection)
        if not args.fetch:
            print("Dry-run: literal source-discovery plan validated. No environment values, clients, requests, cache/file writes, source text, hashes, model, spending or review. Add --fetch explicitly to inspect source data.", file=out)
            return 0
        env = os.environ if environment is None else environment
        contact = validate_user_agent(env.get("SEC_USER_AGENT", ""))
        sec = SECClient(user_agent=contact)
        result = discover(config, metadata_service=RecentFilingService(sec, (config.filing_id,)),
                          document_client=DocumentClient(contact, throttle=sec.throttle))
        print(json.dumps(result, ensure_ascii=True, allow_nan=False, indent=2), file=out)
        return 0
    except Exception:
        print("Source discovery failed validation or acquisition; no substitute, model call or receipt is claimed. No source body, operator identity or raw error is printed.", file=err)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
