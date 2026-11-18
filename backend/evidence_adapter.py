"""Pure SEC extraction-to-evidence seam; no network, model or implicit rights."""
from __future__ import annotations

from dataclasses import dataclass
from hashlib import sha256
import json
import re

from .documents import DocumentError, ExtractedDocument, MAX_EXCERPT_CHARACTERS, validate_filing_url
from .research import ResearchValidationError, SourceEvidence, SourcePermissions
from .research_api import COMPANY_BY_SYMBOL


ADAPTER_VERSION = "sec-evidence-adapter/1.0.0"
DOCUMENT_SCOPE = "primary_filing_excerpt"
SCOPE_LIMITATION = (
    "Primary filing excerpt only; exhibits, an earnings release, a transcript "
    "and complete company research have not been established by this adapter."
)
_FILING_ID = re.compile(r"sec:([0-9]{10}):([0-9]{10}-[0-9]{2}-[0-9]{6})", re.ASCII)


class EvidenceAdapterError(ResearchValidationError):
    """The extraction and verified metadata cannot be bound consistently."""


@dataclass(frozen=True)
class VerifiedSourceMetadata:
    """Explicit caller assertions, checked for consistency, not authenticity.

    source_id is the canonical SEC filing ID from validated metadata, not a
    reader alias such as E1. The caller must verify the descriptor's origin.
    """
    source_id: str
    title: str
    company_symbol: str
    expected_source_url: str
    published_at: str
    is_demo: bool


@dataclass(frozen=True)
class AdaptedEvidence:
    evidence: SourceEvidence
    company_symbol: str
    company_cik: str
    filing_id: str
    raw_sha256: str
    parser_version: str
    truncated: bool
    limitations: tuple[str, ...]
    document_scope: str = DOCUMENT_SCOPE
    adapter_version: str = ADAPTER_VERSION


def _bounded_text(value: object, name: str, maximum: int) -> str:
    if not isinstance(value, str) or not value.strip() or len(value) > maximum:
        raise EvidenceAdapterError(f"Invalid or oversized {name}.")
    return value


def adapt_document(
    document: ExtractedDocument, *, metadata: VerifiedSourceMetadata,
    permissions: SourcePermissions,
) -> AdaptedEvidence:
    """Bind one primary-filing excerpt to explicit metadata and rights.

    This does not grant display/model permission or approve publication.
    SourcePermissions is retained exactly; the research core must check it at
    the intended use time. Keep the wrapper's scope/limitations with the packet.
    """
    if not isinstance(document, ExtractedDocument) or not isinstance(metadata, VerifiedSourceMetadata):
        raise EvidenceAdapterError("An extracted document and explicit verified metadata are required.")
    if not isinstance(permissions, SourcePermissions):
        raise EvidenceAdapterError("An explicit source-permissions object is required.")
    if type(metadata.is_demo) is not bool or metadata.is_demo:
        raise EvidenceAdapterError("Demo content cannot enter the primary-filing evidence adapter.")
    if not isinstance(metadata.company_symbol, str) or metadata.company_symbol not in COMPANY_BY_SYMBOL:
        raise EvidenceAdapterError("The company is outside this adapter's verified SEC universe.")
    company = COMPANY_BY_SYMBOL[metadata.company_symbol]
    filing_id = _bounded_text(metadata.source_id, "canonical filing ID", 100)
    filing = _FILING_ID.fullmatch(filing_id)
    if filing is None or filing[1] != company["cik"]:
        raise EvidenceAdapterError("The filing identity does not match the company.")
    title = _bounded_text(metadata.title, "source title", 300)
    try:
        expected_url = validate_filing_url(metadata.expected_source_url)
        actual_url = validate_filing_url(document.source_url)
    except DocumentError as exc:
        raise EvidenceAdapterError(str(exc)) from None
    if actual_url != expected_url:
        raise EvidenceAdapterError("The extracted source URL conflicts with the verified descriptor.")
    segments = expected_url.split("/")
    if segments[-3] != str(int(company["cik"])) or segments[-2] != filing[2].replace("-", ""):
        raise EvidenceAdapterError("The archive URL conflicts with the company or accession identity.")
    if document.published_at != metadata.published_at:
        raise EvidenceAdapterError("The source publication time conflicts with the verified descriptor.")
    if document.coverage != "source_excerpt" or type(document.truncated) is not bool:
        raise EvidenceAdapterError("Only explicitly scoped source excerpts are supported.")
    excerpt = _bounded_text(document.text, "extracted text", MAX_EXCERPT_CHARACTERS)
    raw_hash = _bounded_text(document.raw_sha256, "raw SHA-256", 64)
    if not re.fullmatch(r"[0-9a-f]{64}", raw_hash, re.ASCII):
        raise EvidenceAdapterError("The extraction needs a valid raw-byte SHA-256.")
    parser_version = _bounded_text(document.parser_version, "parser version", 100)
    if not isinstance(document.limitations, tuple) or len(document.limitations) > 20:
        raise EvidenceAdapterError("Extraction limitations must be an immutable bounded tuple.")
    for limitation in document.limitations:
        _bounded_text(limitation, "extraction limitation", 1_000)
    limitations = tuple(dict.fromkeys((*document.limitations, SCOPE_LIMITATION)))

    # Hash the complete extraction receipt, not merely a mutable reader alias.
    # Publication and original retrieval remain distinct and are both bound.
    snapshot = {
        "adapter_version": ADAPTER_VERSION,
        "filing_id": filing_id,
        "company_symbol": metadata.company_symbol,
        "company_cik": company["cik"],
        "source_url": expected_url,
        "title": title,
        "published_at": document.published_at,
        "retrieved_at": document.retrieved_at,
        "raw_sha256": raw_hash,
        "parser_version": parser_version,
        "text": excerpt,
        "truncated": document.truncated,
        "document_scope": DOCUMENT_SCOPE,
        "limitations": limitations,
    }
    # Constructing SourceEvidence applies the research core's strict timestamp,
    # excerpt and provenance checks before accepting the adapter result.
    try:
        fingerprint = sha256(json.dumps(
            snapshot, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False,
        ).encode("utf-8")).hexdigest()
        evidence = SourceEvidence(
            id=f"evidence:{fingerprint}", source_version=f"sec-extraction:{fingerprint}",
            url=expected_url, title=title, excerpt=excerpt,
            published_at=document.published_at, retrieved_at=document.retrieved_at,
            permissions=permissions, acquisition="source_excerpt", is_demo=False,
        )
    except (ResearchValidationError, TypeError, ValueError, UnicodeError) as exc:
        raise EvidenceAdapterError("The extraction has invalid evidence provenance or timestamps.") from exc
    return AdaptedEvidence(
        evidence=evidence, company_symbol=metadata.company_symbol, company_cik=company["cik"],
        filing_id=filing_id, raw_sha256=raw_hash, parser_version=parser_version,
        truncated=document.truncated, limitations=limitations,
    )
