"""Pure bounded literal passage records/selection, shared independently of CLI.

No acquisition, model, environment, persistence or executable entry point. The
shared record identity is stable when source_discovery runs as __main__.

Design: docs/design/data-sources.md
"""
from __future__ import annotations

from dataclasses import dataclass

from .documents import MAX_NORMALIZED_CHARACTERS


class DiscoveryError(ValueError):
    """Raised when a literal passage search request is out of bounds."""
    pass


def validate_discovery(query, maximum_matches=5, snippet_characters=1200):
    """Validate a literal search: 2-200 character query, 1-5 matches, 200-1,200 snippet characters."""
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
    """One literal match: its character range and the surrounding snippet."""
    start_character: int
    end_character: int
    snippet_start_character: int
    snippet_end_character: int
    text: str


@dataclass(frozen=True)
class DiscoveredDocument:
    """Result of a literal search over one normalized filing, with source hashes and matches."""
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


