"""Private owner inspection DTO; never a publication or a v1 reader brief.

The caller must authenticate the local operator and verify publication absence.
This projection does not grant display rights, create reviews or acquire sources.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

from dataclasses import replace
from decimal import Decimal
import json

from .documents import validate_filing_url
from .financial_comparisons import project_comparisons
from .research import (
    GenerationProvenance, ResearchPacket, ResearchVersion, _hash, _instant,
    _primitive, validate_draft,
)


MAX_OWNER_RESPONSE_BYTES = 2_000_000
OWNER_WARNINGS = (
    "Private AI draft: human review has not been verified and this record is not published research.",
    "Source quotations are attributed assertions. Structural and arithmetic checks do not establish semantic accuracy or complete company coverage.",
    "Inspection reads a saved version; it does not fetch new sources, run AI or monitor this company. Public source-display permissions are not implied.",
)


class OwnerUnavailable(ValueError):
    """Missing, wrong-company, published or expired records share one response."""


class OwnerProjectionError(ValueError):
    """A saved record cannot be represented faithfully in the private DTO."""


def _text(value, maximum=300):
    if not isinstance(value, str) or not value.strip() or len(value) > maximum:
        raise OwnerProjectionError("Invalid private research metadata.")
    return value


def _verified(version, *, company, now):
    """Recheck the immutable record, acquisition and clocks without publication."""
    if not isinstance(version, ResearchVersion) or not isinstance(version.packet, ResearchPacket) or not isinstance(version.provenance, GenerationProvenance):
        raise OwnerProjectionError("A typed saved research version is required.")
    packet, provenance = version.packet, version.provenance
    if packet.company_id != company["cik"]:
        raise OwnerUnavailable()
    if version.state != "review_required" or version.is_demo is not False or packet.is_demo is not False or provenance.is_test is not False:
        raise OwnerProjectionError("Only non-demo saved AI drafts are inspectable here.")
    read_at = _instant(now)
    if not _instant(provenance.started_at) <= _instant(provenance.completed_at) <= read_at:
        raise OwnerProjectionError("Generation clocks are inconsistent.")
    for key in ("provider", "model", "policy_version"):
        _text(getattr(provenance, key))
    if any(type(getattr(provenance, key)) is not int or not 0 <= getattr(provenance, key) <= 1_000_000 for key in ("input_tokens", "output_tokens")):
        raise OwnerProjectionError("Generation usage is invalid.")
    cost = provenance.measured_cost_usd
    if not isinstance(cost, Decimal) or not cost.is_finite() or cost < 0 or len(str(cost)) > 80:
        raise OwnerProjectionError("Generation cost is invalid.")
    for source in packet.evidence:
        replace(source.permissions)
        replace(source)
        if source.acquisition != "source_excerpt" or source.is_demo is not False:
            raise OwnerProjectionError("Actual acquired source excerpts are required.")
        validate_filing_url(source.url)
        if int(source.url.split("/")[6]) != int(company["cik"]):
            raise OwnerProjectionError("Source issuer does not match this company.")
        if _instant(source.retrieved_at) > _instant(provenance.started_at):
            raise OwnerProjectionError("Source retrieval follows generation.")
    replace(packet)
    if provenance.packet_hash != packet.fingerprint or version.id != "research:" + _hash({"packet": packet.fingerprint, "draft": version.draft, "provenance": provenance}):
        raise OwnerProjectionError("Saved research identity is inconsistent.")
    if validate_draft(json.loads(provenance.raw_output_json), packet, policy_version=provenance.policy_version) != version.draft:
        raise OwnerProjectionError("Saved research differs from validated output.")
    return version


def source_access_expired(version, *, now):
    """True if any source's display permission has expired at `now`."""
    read_at = _instant(now)
    return any(source.permissions.expires_at is not None and read_at >= _instant(source.permissions.expires_at)
               for source in version.packet.evidence)


def project_summary(version, *, company, now):
    """Short list entry for a private draft; the title is hidden once source access has expired."""
    _verified(version, company=company, now=now)
    return {
        "version_id": version.id, "event_id": version.packet.event_id,
        "title": "Private draft unavailable" if source_access_expired(version, now=now) else version.draft.title,
        "generated_at": version.provenance.completed_at, "state": "review_required",
    }


def project_owner_draft(version, *, company, now):
    """Full owner-draft-v1 projection of a verified private research version.

    Raises OwnerUnavailable when any source permission has expired. Adds a
    warning when saved calculations fall outside the supported comparisons.
    """
    _verified(version, company=company, now=now)
    if source_access_expired(version, now=now):
        raise OwnerUnavailable()
    packet, provenance = version.packet, version.provenance
    comparisons = project_comparisons(packet)
    warnings = list(OWNER_WARNINGS)
    if len(comparisons) != len(packet.calculations):
        warnings.append("Some saved calculations are outside the supported three-comparison YoY display scope; no substitute calculation was generated.")
    def claims(values):
        return [{"text": claim.text, "citations": _primitive(claim.citations), "qualifier": claim.qualifier} for claim in values]
    sources = [{key: _primitive(getattr(source, key)) for key in (
        "id", "source_version", "title", "url", "published_at", "retrieved_at", "excerpt", "acquisition", "permissions",
    )} for source in packet.evidence]
    return {
        "schema_version": "owner-draft-v1", "inspected_at": now,
        "access": "private_owner", "state": "review_required", "review_status": "not_verified",
        "publication_status": "unpublished", "version_id": version.id,
        "event_id": packet.event_id, "packet_hash": packet.fingerprint, "company": dict(company),
        "draft": {"title": version.draft.title, "summary": version.draft.summary,
                  "facts": claims(version.draft.facts), "interpretations": claims(version.draft.interpretations),
                  "questions": list(version.draft.questions)},
        "sources": sources, "comparisons": comparisons, "unknowns": list(packet.unknowns),
        "provenance": {key: _primitive(getattr(provenance, key)) for key in (
            "provider", "model", "policy_version", "packet_hash", "started_at", "completed_at",
            "input_tokens", "output_tokens", "measured_cost_usd",
        )},
        "warnings": warnings,
    }
