"""Local manual research inspection/publication CLI; no model or HTTP routes.

Possession of a local receipt does not authenticate a production reviewer. An
authorized operator must inspect the actual sources and author that receipt.

Design: docs/design/operations.md
"""
from __future__ import annotations

import argparse
from dataclasses import fields
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import sqlite3
import sys

from .research import ResearchValidationError, ReviewReceipt, publish_research
from .storage import PilotStore, StorageError


MAX_REVIEW_BYTES = 16_000
_VERSION = re.compile(r"research:[0-9a-f]{64}\Z", re.ASCII)
_HASH = re.compile(r"[0-9a-f]{64}\Z", re.ASCII)
_STAMP = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})\Z", re.ASCII)


class OperatorError(ValueError):
    """Raised for an operator CLI failure that is safe to print."""
    pass


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="microseconds").replace("+00:00", "Z")


def _timestamp(value: object) -> str:
    if not isinstance(value, str) or len(value) > 40 or not _STAMP.fullmatch(value):
        raise OperatorError("Timestamps need ISO 8601 seconds and an explicit timezone.")
    try:
        if not value.endswith("Z"):
            hours, minutes = map(int, value[-5:].split(":"))
            if hours > 23 or minutes > 59:
                raise ValueError()
        datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        raise OperatorError("Timestamp has an invalid calendar date, time or timezone.") from None
    return value


def _version(value: str) -> str:
    if not _VERSION.fullmatch(value):
        raise OperatorError("Supply an exact content-addressed research version ID.")
    return value


def _pairs(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise OperatorError("Review receipt has a duplicate JSON field.")
        result[key] = value
    return result


def load_review(path: Path, *, version_id: str) -> ReviewReceipt:
    """Load only an explicitly authored, bounded and exactly shaped receipt."""
    try:
        if not path.is_file():
            raise OperatorError("Review receipt must be a preexisting regular file.")
        with path.open("rb") as stream:
            raw = stream.read(MAX_REVIEW_BYTES + 1)
    except OSError:
        raise OperatorError("The manually authored review receipt could not be read.") from None
    if len(raw) > MAX_REVIEW_BYTES:
        raise OperatorError("Review receipt exceeds the 16 KB bound.")
    try:
        receipt = json.loads(raw.decode("utf-8"), object_pairs_hook=_pairs)
    except (UnicodeError, json.JSONDecodeError):
        raise OperatorError("Review receipt must be a complete UTF-8 JSON object.") from None
    if not isinstance(receipt, dict) or set(receipt) != {field.name for field in fields(ReviewReceipt)}:
        raise OperatorError("Review receipt has missing or unknown fields.")
    for key, maximum in (("reviewer_id", 200), ("notes", 2_000)):
        value = receipt[key]
        if not isinstance(value, str) or not value.strip() or len(value) > maximum:
            raise OperatorError("An explicit reviewer identity and substantive bounded review notes are required.")
    if receipt["version_id"] != version_id:
        raise OperatorError("Review receipt does not match the requested research version.")
    if not isinstance(receipt["packet_hash"], str) or not _HASH.fullmatch(receipt["packet_hash"]):
        raise OperatorError("Review receipt needs the exact source-packet hash.")
    for key in ("approved", "semantic_entailment_checked", "numeric_context_checked"):
        if type(receipt[key]) is not bool:
            raise OperatorError("Review approval and source/numeric checks must be explicit JSON booleans.")
    _timestamp(receipt["reviewed_at"])
    return ReviewReceipt(**receipt)


def _quoted(value) -> str:
    # JSON quoting preserves recoverable source text while preventing a quoted
    # filing/model string from injecting terminal control sequences.
    return json.dumps(str(value), ensure_ascii=False)


def show_version(store: PilotStore, version_id: str, *, out) -> None:
    """Print a stored research version for manual review: identity, provenance, draft, sources and unknowns."""
    version = store.get_version(version_id)
    if version is None:
        raise OperatorError("No stored research version matches this ID.")
    packet, provenance = version.packet, version.provenance
    print("LOCAL OPERATOR REVIEW — inspection is not approval or publication", file=out)
    print("Dynamic text is JSON-quoted; escapes preserve the exact stored text.", file=out)
    for name, value in (("Version ID", version.id), ("Packet hash", packet.fingerprint),
                        ("Stored version state", version.state), ("Company ID", packet.company_id),
                        ("Event ID", packet.event_id), ("Scope", packet.scope), ("Synthetic/test record", version.is_demo)):
        print(f"{name}: {_quoted(value)}", file=out)
    print("State above is the immutable draft state, not a current publication-status lookup.", file=out)
    print("\nGENERATION PROVENANCE", file=out)
    for name in ("provider", "model", "is_test", "policy_version", "packet_hash", "started_at", "completed_at", "input_tokens", "output_tokens", "measured_cost_usd"):
        print(f"{name}: {_quoted(getattr(provenance, name))}", file=out)
    print("\nTITLE AND SUMMARY (summary is an attributed source quotation)", file=out)
    print(_quoted(version.draft.title), file=out)
    print(_quoted(version.draft.summary), file=out)
    print("\nSOURCE EXCERPTS — inspect original context and missing attachments yourself", file=out)
    for evidence in packet.evidence:
        for name, value in (("Evidence ID", evidence.id), ("Source version", evidence.source_version),
                            ("Title", evidence.title), ("Original URL", evidence.url),
                            ("Published", evidence.published_at), ("Actually retrieved", evidence.retrieved_at),
                            ("Acquisition", evidence.acquisition), ("Synthetic", evidence.is_demo),
                            ("Permission basis (operator assertion)", evidence.permissions.basis),
                            ("Permission expiry", evidence.permissions.expires_at)):
            print(f"{name}: {_quoted(value)}", file=out)
        print("Exact stored excerpt:", file=out)
        print(_quoted(evidence.excerpt), file=out)
        print(file=out)
    print("\nEXTRACTIVE FACTS AND QUALIFIED INTERPRETATIONS", file=out)
    for label, claims in (("Source fact quotation", version.draft.facts), ("Unclassified interpretation", version.draft.interpretations)):
        for claim in claims:
            print(f"{label}: {_quoted(claim.text)}", file=out)
            if claim.qualifier:
                print("Qualifier: " + _quoted(claim.qualifier), file=out)
            for citation in claim.citations:
                print(f"Cites {_quoted(citation.evidence_id)} / {_quoted(citation.source_version)}: {_quoted(citation.quote)}", file=out)
    print("\nKNOWN UNKNOWNS AND OPEN QUESTIONS", file=out)
    if not packet.unknowns and not version.draft.questions:
        print("None recorded; this is not proof of complete research coverage.", file=out)
    for question in (*packet.unknowns, *version.draft.questions):
        print("- " + _quoted(question), file=out)
    print("\nNORMALIZED FACTS AND DETERMINISTIC CALCULATIONS", file=out)
    for fact in packet.facts:
        print(f"{_quoted(fact.id)}: entity={_quoted(fact.entity)} metric={_quoted(fact.metric)} definition={_quoted(fact.definition)} value={_quoted(fact.value)} unit={_quoted(fact.unit)} currency={_quoted(fact.currency)} scale={_quoted(fact.scale)} period={_quoted(fact.period_start)}..{_quoted(fact.period_end)} fiscal={_quoted(fact.fiscal_period)} basis={_quoted(fact.accounting_basis)} scope={_quoted(fact.scope)} kind={_quoted(fact.fact_kind)}", file=out)
        for citation in fact.citations:
            print(f"Cites {_quoted(citation.evidence_id)} / {_quoted(citation.source_version)}: {_quoted(citation.quote)}", file=out)
    for calculation in packet.calculations:
        print(f"{_quoted(calculation.id)}: {_quoted(calculation.previous_fact_id)} -> {_quoted(calculation.current_fact_id)}; basis={_quoted(calculation.comparison_basis)}; formula={_quoted(calculation.formula)}; result={_quoted(calculation.result)} {_quoted(calculation.result_unit)}", file=out)
    print("\nVerify semantic entailment, financial period/unit/context and source permissions before authoring a review receipt. This command does not create one.", file=out)


def parser() -> argparse.ArgumentParser:
    """Build the operator CLI parser with init, show and publish commands."""
    result = argparse.ArgumentParser(description=__doc__)
    commands = result.add_subparsers(dest="command", required=True)
    initialize = commands.add_parser("init", help="Create a new empty local pilot DB; never seed research or approvals")
    initialize.add_argument("--db", required=True, type=Path)
    show = commands.add_parser("show", help="Read an exact stored version, its sources, unknowns and provenance")
    show.add_argument("--db", required=True, type=Path)
    show.add_argument("--version", required=True)
    publish = commands.add_parser("publish", help="Publish using an existing manually authored substantive review JSON")
    publish.add_argument("--db", required=True, type=Path)
    publish.add_argument("--version", required=True)
    publish.add_argument("--review-json", required=True, type=Path)
    publish.add_argument("--published-at", help="Explicit publication timestamp; defaults to current UTC, never the review time")
    return result


def main(argv=None, *, out=None, err=None) -> int:
    """CLI entry point; returns 0 on success, 1 on a reported failure."""
    out, err = out or sys.stdout, err or sys.stderr
    args = parser().parse_args(argv)
    try:
        if args.command == "init":
            # Exclusive creation prevents initialization from migrating or
            # modifying an existing file. Restrict newly created DB permissions.
            try:
                descriptor = os.open(args.db, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
            except FileExistsError:
                raise OperatorError("Initialization requires a new path; the existing file was not modified.") from None
            os.close(descriptor)
            with PilotStore(args.db):
                pass
            print("Initialized empty local pilot database; no research, review or publication was seeded.", file=out)
            return 0

        version_id = _version(args.version)
        if args.command == "show":
            with PilotStore(args.db, read_only=True) as store:
                show_version(store, version_id, out=out)
            return 0

        # Parse and substantively validate before opening any writer connection.
        review = load_review(args.review_json, version_id=version_id)
        publication_time = _timestamp(args.published_at if args.published_at is not None else utc_now())
        with PilotStore(args.db, read_only=True) as reader:
            version = reader.get_version(version_id)
            if version is None:
                raise OperatorError("Publication requires an existing stored research version.")
            publish_research(version, review, published_at=publication_time)
        with PilotStore(args.db) as writer:
            published = writer.publish(version_id, review, published_at=publication_time)
        print("Published research version: " + published.version.id, file=out)
        print("Original publication timestamp: " + published.published_at, file=out)
        print("Reviewer identity from manual receipt: " + _quoted(published.review.reviewer_id), file=out)
        print("Local publication only; no network delivery, model call or reader export occurred.", file=out)
        return 0
    except (OperatorError, ResearchValidationError, StorageError, OSError, sqlite3.Error) as exc:
        print("Operator action failed: " + str(exc), file=err)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
