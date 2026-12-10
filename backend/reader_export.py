"""Conservative, live-only export from reviewed research to reader API v1.

This adapter performs no I/O. Caller authenticates the substantive reviewer and
resolves the curated company identity before supplying the published record.
It is not an approval route and never creates bull/bear stances from an
unclassified interpretation. The immutable research record remains authoritative.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

from collections.abc import Mapping
from datetime import date, datetime, timezone
import re
from urllib.parse import urlsplit

from .research import (
    GenerationProvenance, PublishedResearch, ResearchPacket, ResearchValidationError,
    ResearchVersion, ReviewReceipt, publish_research,
)
from .financial_comparisons import ComparisonError, project_comparisons


READER_EXPORT_LIMITATIONS = (
    "Reader v1 displays reviewed source quotations, qualified interpretations and up to three supported year-over-year source-figure comparisons. Other calculation kinds or precision remain in the full research record; this is not complete financial coverage, and bull/bear positions are not inferred.",
    "Quoted filing statements are attributed source assertions, not independently verified investment conclusions. Review covers only the acquired excerpts.",
)

_STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})\Z", re.ASCII)
_DAY = re.compile(r"\d{4}-\d{2}-\d{2}\Z", re.ASCII)
_SYMBOL = re.compile(r"[A-Z][A-Z0-9.\-]{0,14}\Z", re.ASCII)
_CIK = re.compile(r"\d{10}\Z", re.ASCII)
_SEC_HOSTS = frozenset({"sec.gov", "www.sec.gov", "data.sec.gov"})


class ReaderExportError(ResearchValidationError):
    """A reviewed record cannot safely be represented by the current reader."""


def _instant(value: object, *, date_allowed: bool = False) -> datetime:
    if not isinstance(value, str) or len(value) > 40:
        raise ReaderExportError("A valid bounded source or export timestamp is required.")
    try:
        if date_allowed and _DAY.fullmatch(value):
            return datetime.combine(date.fromisoformat(value), datetime.min.time(), timezone.utc)
        if not _STAMP.fullmatch(value):
            raise ValueError()
        if not value.endswith("Z"):
            hour, minute = map(int, value[-5:].split(":"))
            if hour > 23 or minute > 59:
                raise ValueError()
        return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(timezone.utc)
    except ValueError:
        raise ReaderExportError("A valid source or export timestamp is required.") from None


def _company(company: Mapping[str, str]) -> None:
    if not isinstance(company, Mapping) or set(company) != {"symbol", "name", "cik"}:
        raise ReaderExportError("Supply a verified v1 company record with symbol, name and CIK.")
    if not isinstance(company["symbol"], str) or not _SYMBOL.fullmatch(company["symbol"]):
        raise ReaderExportError("Company symbol is invalid.")
    if not isinstance(company["name"], str) or not company["name"].strip() or len(company["name"]) > 300:
        raise ReaderExportError("Company name is invalid.")
    if not isinstance(company["cik"], str) or not _CIK.fullmatch(company["cik"]) or int(company["cik"]) == 0:
        raise ReaderExportError("Company CIK must be a zero-padded, nonzero ten-digit identifier.")


def _source_url(value: str) -> None:
    try:
        url = urlsplit(value)
        valid = (
            value.startswith("https://")
            and not any(ord(char) < 33 for char in value)
            and url.hostname is not None
            and url.hostname.lower() in _SEC_HOSTS
            and url.port in (None, 443)
            and url.username is None and url.password is None
        )
    except (TypeError, ValueError):
        valid = False
    if not valid:
        raise ReaderExportError("Live reader v1 only supports original official SEC evidence URLs.")


def export_brief(published: PublishedResearch, *, company: Mapping[str, str], now: str) -> dict:
    """Export one revalidated published record, preserving its source bindings.

    `now` is an explicit export timestamp, not a replacement retrieval date.
    Only live records are supported. Return the constants above alongside the
    feed's warnings; they are not additional fields on the strict v1 brief.
    """
    _company(company)
    exported_at = _instant(now)
    if not isinstance(published, PublishedResearch) or published.state != "published":
        raise ReaderExportError("Only a substantively reviewed, published research record can be exported.")
    if _instant(published.published_at) > exported_at:
        raise ReaderExportError("Export cannot precede the research publication.")

    version = published.version
    if not isinstance(version, ResearchVersion) or not isinstance(published.review, ReviewReceipt) or not isinstance(version.packet, ResearchPacket) or not isinstance(version.provenance, GenerationProvenance):
        raise ReaderExportError("Publication must contain a typed research version, packet, provenance and substantive review.")
    if version.packet.company_id != company["cik"]:
        raise ReaderExportError("The research packet is not bound to this company's CIK.")
    if version.is_demo or version.packet.is_demo or version.provenance.is_test or any(e.is_demo for e in version.packet.evidence):
        raise ReaderExportError("Synthetic or test research cannot enter this live-only export lane.")

    # Validate the original receipt and immutable output, then recheck current
    # permission expiry at export time. This never substitutes a new receipt or
    # claims that a source was fetched, generated or reviewed again.
    try:
        publish_research(version, published.review, published_at=published.published_at)
        publish_research(version, published.review, published_at=now)
    except (ResearchValidationError, TypeError, AttributeError, KeyError, ValueError):
        raise ReaderExportError("Publication identity, substantive review or current source permission could not be verified.") from None

    sources = []
    for evidence in version.packet.evidence:
        if evidence.acquisition != "source_excerpt":
            raise ReaderExportError("Reader research export requires actually acquired source excerpts.")
        _source_url(evidence.url)
        if _instant(evidence.retrieved_at) > exported_at:
            raise ReaderExportError("A source retrieval cannot be later than this export.")
        sources.append({
            "id": evidence.id,
            "title": evidence.title,
            "url": evidence.url,
            "published_at": evidence.published_at,
            "retrieved_at": evidence.retrieved_at,
            "excerpt": evidence.excerpt,
        })

    facts = [{
        "text": claim.text,
        "evidence_ids": list(dict.fromkeys(citation.evidence_id for citation in claim.citations)),
        "type": "fact",
    } for claim in version.draft.facts]

    # These interpretations belong to the immutable version reviewed above.
    # Preserve their enforced qualification in the reader's existing claim
    # shape, without assigning a stance or truncating reviewed reasoning.
    analysis = []
    for claim in version.draft.interpretations:
        qualified_text = f"{claim.text} {claim.qualifier}"
        if len(qualified_text) > 2000:
            raise ReaderExportError("Qualified analysis exceeds the reader's 2000-character limit.")
        analysis.append({
            "text": qualified_text,
            "evidence_ids": list(dict.fromkeys(citation.evidence_id for citation in claim.citations)),
            "type": "interpretation",
        })

    try:
        comparisons = project_comparisons(version.packet)
    except ComparisonError:
        raise ReaderExportError("Reviewed comparisons could not be projected with faithful identity, source context and arithmetic.") from None

    return {
        "id": version.id,
        "symbol": company["symbol"],
        "company_name": company["name"],
        "title": version.draft.title,
        "published_at": max(sources, key=lambda source: _instant(source["published_at"], date_allowed=True))["published_at"],
        "retrieved_at": max(sources, key=lambda source: _instant(source["retrieved_at"]))["retrieved_at"],
        "kind": "company_update",
        "summary": version.draft.summary,
        "facts": facts,
        "analysis": analysis,
        "bull_case": [],
        "bear_case": [],
        "watch_next": list(version.draft.questions),
        "sources": sources,
        "coverage": "source_excerpt",
        "is_demo": False,
        **({"comparisons": comparisons} if comparisons else {}),
    }
