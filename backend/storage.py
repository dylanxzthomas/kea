"""SQLite local-pilot persistence. Hosted production still targets PostgreSQL.

No network, default database path, credentials or public endpoints. A caller must
supply the reviewed storage basis; SourcePermissions alone grants no storage use.

Design: docs/design/backend-services.md
"""
from __future__ import annotations

from dataclasses import fields, is_dataclass
from decimal import Decimal
from datetime import datetime
from hashlib import sha256
import json
import re
from pathlib import Path
import sqlite3
from urllib.parse import quote

from .research import (
    Citation, ComparableChange, GenerationProvenance, NormalizedFact,
    PublishedResearch, ResearchPacket, ResearchValidationError, ResearchVersion,
    ReviewReceipt, SourceEvidence, SourcePermissions, ValidatedClaim,
    ValidatedDraft, publish_research, validate_draft,
)

SCHEMA_VERSION = 1
MAX_SNAPSHOT_BYTES = 2_000_000
MAX_PUBLICATION_SCAN = 100


class StorageError(ValueError):
    """Raised when stored research is missing, conflicting or fails verification."""
    pass


def _plain(value):
    if isinstance(value, Decimal):
        return str(value)
    if is_dataclass(value):
        return {f.name: _plain(getattr(value, f.name)) for f in fields(value)}
    if isinstance(value, (tuple, list)):
        return [_plain(v) for v in value]
    if isinstance(value, dict):
        return {k: _plain(v) for k, v in value.items()}
    return value


def _json(value):
    result = json.dumps(_plain(value), ensure_ascii=False, allow_nan=False,
                        sort_keys=True, separators=(",", ":"))
    if len(result.encode()) > MAX_SNAPSHOT_BYTES:
        raise StorageError("Snapshot exceeds the local pilot storage bound.")
    return result


def _hash(value):
    return sha256(_json(value).encode()).hexdigest()


def _basis(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 1000:
        raise StorageError("An explicit reviewed storage basis is required.")
    return value


def _load_snapshot(snapshot, digest):
    # SQL projections below withhold oversized values before Python retrieves
    # them; retain a second check before any JSON parsing or hashing.
    if not isinstance(snapshot, str) or len(snapshot.encode()) > MAX_SNAPSHOT_BYTES or not isinstance(digest, str) or not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise StorageError("Stored snapshot size or checksum format is invalid.")
    def pairs(items):
        result = {}
        for key, value in items:
            if key in result:
                raise ValueError("Duplicate stored JSON field.")
            result[key] = value
        return result
    try:
        value = json.loads(snapshot, object_pairs_hook=pairs,
                           parse_constant=lambda _: (_ for _ in ()).throw(ValueError()))
    except (ValueError, TypeError, RecursionError):
        raise StorageError("Stored snapshot JSON could not be verified.") from None
    if _hash(value) != digest:
        raise StorageError("Stored snapshot checksum mismatch.")
    return value


def _construct(cls, snapshot, **changes):
    if not isinstance(snapshot, dict) or set(snapshot) != {f.name for f in fields(cls)}:
        raise StorageError("Stored snapshot has an unknown or missing field.")
    return cls(**(snapshot | changes))


def _evidence(value):
    return _construct(SourceEvidence, value, permissions=_construct(SourcePermissions, value["permissions"]))


def _citation(value):
    return _construct(Citation, value)


def _version(value):
    """Closed v1 codec; no pickle, dynamic imports or guessed class names."""
    packet = value["packet"]
    facts = tuple(_construct(NormalizedFact, f, value=Decimal(f["value"]),
                            scale=Decimal(f["scale"]), citations=tuple(map(_citation, f["citations"])))
                  for f in packet["facts"])
    calculations = tuple(_construct(ComparableChange, c, result=Decimal(c["result"])) for c in packet["calculations"])
    packet = _construct(ResearchPacket, packet, evidence=tuple(map(_evidence, packet["evidence"])),
                        facts=facts, calculations=calculations, unknowns=tuple(packet["unknowns"]))
    draft = value["draft"]
    def claims(name):
        return tuple(_construct(ValidatedClaim, c, citations=tuple(map(_citation, c["citations"]))) for c in draft[name])
    draft = _construct(ValidatedDraft, draft, facts=claims("facts"), interpretations=claims("interpretations"),
                       questions=tuple(draft["questions"]))
    provenance = value["provenance"]
    provenance = _construct(GenerationProvenance, provenance, measured_cost_usd=Decimal(provenance["measured_cost_usd"]))
    version = _construct(ResearchVersion, value, packet=packet, draft=draft, provenance=provenance)
    expected = "research:" + _hash({"packet": packet.fingerprint, "draft": draft, "provenance": provenance})
    if version.id != expected or version.state != "review_required" or type(version.is_demo) is not bool:
        raise StorageError("Stored research identity/state is invalid.")
    if validate_draft(json.loads(provenance.raw_output_json), packet, policy_version=provenance.policy_version) != draft:
        raise StorageError("Stored research differs from validated provider output.")
    return version


class PilotStore:
    """Single-process local adapter; methods use atomic SQLite transactions.

    Reviewer authentication is an operator boundary, not supplied by this class.
    No API should expose publish/save_review directly to unauthenticated readers.
    """
    def __init__(self, path, *, read_only: bool = False):
        self.read_only = read_only
        address = "file:" + quote(str(Path(path).resolve()), safe="/") + "?mode=ro" if read_only else path
        self.connection = sqlite3.connect(address, timeout=5, isolation_level=None, uri=read_only)
        self.connection.execute("PRAGMA foreign_keys = ON")
        try:
            if read_only:
                if self.connection.execute("PRAGMA user_version").fetchone()[0] != SCHEMA_VERSION:
                    raise StorageError("Unsupported database schema; reader never migrates it.")
                return
            self.connection.execute("BEGIN IMMEDIATE")
            version = self.connection.execute("PRAGMA user_version").fetchone()[0]
            if version not in (0, SCHEMA_VERSION):
                raise StorageError("Unsupported pilot database schema; no migration was attempted.")
            if version == 0:
                statements = (
                    "CREATE TABLE evidence (id TEXT NOT NULL, source_version TEXT NOT NULL, snapshot TEXT NOT NULL, digest TEXT NOT NULL, storage_basis TEXT NOT NULL, PRIMARY KEY(id,source_version))",
                    "CREATE TABLE research (id TEXT PRIMARY KEY, company_id TEXT NOT NULL, snapshot TEXT NOT NULL, digest TEXT NOT NULL, storage_basis TEXT NOT NULL)",
                    "CREATE TABLE reviews (id TEXT PRIMARY KEY, version_id TEXT NOT NULL REFERENCES research(id), snapshot TEXT NOT NULL, digest TEXT NOT NULL)",
                    "CREATE TABLE publications (version_id TEXT PRIMARY KEY REFERENCES research(id), review_id TEXT NOT NULL REFERENCES reviews(id), published_at TEXT NOT NULL)",
                    "CREATE INDEX research_company ON research(company_id)",
                )
                for statement in statements:
                    self.connection.execute(statement)
                self.connection.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
            self.connection.execute("COMMIT")
        except Exception:
            if self.connection.in_transaction:
                self.connection.execute("ROLLBACK")
            self.connection.close()
            raise

    def close(self):
        self.connection.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def _atomic(self, operation):
        if self.read_only:
            raise StorageError("Reader connections cannot write or publish.")
        self.connection.execute("BEGIN IMMEDIATE")
        try:
            result = operation()
            self.connection.execute("COMMIT")
            return result
        except Exception:
            self.connection.execute("ROLLBACK")
            raise

    def _insert_evidence(self, evidence, storage_basis):
        snapshot, digest = _json(evidence), _hash(evidence)
        previous = self.connection.execute("SELECT digest, storage_basis FROM evidence WHERE id=? AND source_version=?", (evidence.id, evidence.source_version)).fetchone()
        if previous:
            if previous != (digest, storage_basis):
                raise StorageError("Immutable evidence identity conflicts with stored content or storage basis.")
            return
        self.connection.execute("INSERT INTO evidence VALUES (?,?,?,?,?)", (evidence.id, evidence.source_version, snapshot, digest, storage_basis))

    def save_evidence(self, evidence: SourceEvidence, *, storage_basis: str):
        storage_basis = _basis(storage_basis)
        evidence = _evidence(json.loads(_json(evidence)))
        self._atomic(lambda: self._insert_evidence(evidence, storage_basis))

    def get_evidence(self, evidence_id: str, source_version: str) -> SourceEvidence | None:
        """Operator retrieval; display permission still belongs to publication checks."""
        row = self.connection.execute("SELECT CASE WHEN typeof(snapshot)='text' AND length(CAST(snapshot AS BLOB))<=? THEN snapshot END, CASE WHEN typeof(digest)='text' AND length(digest)=64 THEN digest END FROM evidence WHERE id=? AND source_version=?", (MAX_SNAPSHOT_BYTES, evidence_id, source_version)).fetchone()
        if row is None:
            return None
        try:
            value = _load_snapshot(row[0], row[1])
            evidence = _evidence(value)
            if (evidence.id, evidence.source_version) != (evidence_id, source_version):
                raise StorageError("Stored evidence lookup identity mismatch.")
            return evidence
        except (KeyError, TypeError, ValueError, RecursionError) as exc:
            raise StorageError("Stored evidence could not be verified.") from exc

    def save_version(self, version: ResearchVersion, *, storage_basis: str):
        """Store an immutable research version and its evidence; return its ID.

        Saving the same version again is a no-op; a different digest or storage
        basis under the same ID raises StorageError.
        """
        storage_basis = _basis(storage_basis)
        version = _version(json.loads(_json(version)))
        snapshot, digest = _json(version), _hash(version)
        def operation():
            for evidence in version.packet.evidence:
                self._insert_evidence(evidence, storage_basis)
            previous = self.connection.execute("SELECT digest,storage_basis FROM research WHERE id=?", (version.id,)).fetchone()
            if previous:
                if previous != (digest, storage_basis):
                    raise StorageError("Immutable research identity conflicts with stored content or storage basis.")
                return version.id
            self.connection.execute("INSERT INTO research VALUES (?,?,?,?,?)", (version.id, version.packet.company_id, snapshot, digest, storage_basis))
            return version.id
        return self._atomic(operation)

    def get_version(self, version_id: str) -> ResearchVersion | None:
        """Load and verify a stored research version, or None if absent.

        Oversized or digest-mismatched snapshots raise StorageError.
        """
        row = self.connection.execute("SELECT CASE WHEN typeof(snapshot)='text' AND length(CAST(snapshot AS BLOB))<=? THEN snapshot END, CASE WHEN typeof(digest)='text' AND length(digest)=64 THEN digest END FROM research WHERE id=?", (MAX_SNAPSHOT_BYTES, version_id)).fetchone()
        if row is None:
            return None
        try:
            value = _load_snapshot(row[0], row[1])
            version = _version(value)
            if version.id != version_id:
                raise StorageError("Stored research lookup identity mismatch.")
            return version
        except (KeyError, TypeError, ValueError, ArithmeticError, RecursionError) as exc:
            raise StorageError("Stored research could not be verified.") from exc

    def _insert_review(self, review):
        snapshot, digest = _json(review), _hash(review)
        review_id = "review:" + digest
        self.connection.execute("INSERT OR IGNORE INTO reviews VALUES (?,?,?,?)", (review_id, review.version_id, snapshot, digest))
        return review_id

    def save_review(self, review: ReviewReceipt) -> str:
        """Store a review receipt for an already stored version; return its review ID."""
        review = _construct(ReviewReceipt, json.loads(_json(review)))
        if self.get_version(review.version_id) is None:
            raise StorageError("Review requires a stored research version.")
        # Rejected reviews can be retained, but can never create publication.
        return self._atomic(lambda: self._insert_review(review))

    def publish(self, version_id: str, review: ReviewReceipt, *, published_at: str) -> PublishedResearch:
        """Publish a stored version with an approving review at `published_at`.

        Publication is immutable: republishing with a different review or time
        raises StorageError; a correction needs a new version.
        """
        def operation():
            version = self.get_version(version_id)
            if version is None:
                raise StorageError("Publication requires a stored version.")
            published = publish_research(version, review, published_at=published_at)
            review_id = self._insert_review(review)
            previous = self.connection.execute("SELECT review_id,published_at FROM publications WHERE version_id=?", (version_id,)).fetchone()
            if previous:
                if previous != (review_id, published_at):
                    raise StorageError("Publication is immutable; a correction needs a new research version.")
            else:
                self.connection.execute("INSERT INTO publications VALUES (?,?,?)", (version_id, review_id, published_at))
            return published
        return self._atomic(operation)

    def get_published(self, version_id: str, *, at: str) -> PublishedResearch | None:
        """Return a publication only if it is still eligible to serve at time `at`.

        Re-checks the review and evidence permissions at `at`, and refuses to serve
        before the original publication time.
        """
        row = self.connection.execute("SELECT CASE WHEN typeof(r.snapshot)='text' AND length(CAST(r.snapshot AS BLOB))<=? THEN r.snapshot END, CASE WHEN typeof(r.digest)='text' AND length(r.digest)=64 THEN r.digest END,p.published_at FROM publications p JOIN reviews r ON r.id=p.review_id WHERE p.version_id=?", (MAX_SNAPSHOT_BYTES, version_id)).fetchone()
        if row is None:
            return None
        try:
            review_value = _load_snapshot(row[0], row[1])
            review = _construct(ReviewReceipt, review_value)
            version = self.get_version(version_id)
            published = publish_research(version, review, published_at=row[2])
            # A past publication is no permission to serve after expiry.
            publish_research(version, review, published_at=at)
            if datetime.fromisoformat(at.replace("Z", "+00:00")) < datetime.fromisoformat(row[2].replace("Z", "+00:00")):
                raise StorageError("Publication cannot be served before its original publication time.")
            return published
        except (KeyError, TypeError, ValueError, AttributeError, ArithmeticError, RecursionError) as exc:
            raise StorageError("Stored publication is not currently eligible for display.") from exc

    def list_published(self, company_id: str, *, at: str, limit: int = 100) -> tuple[PublishedResearch, ...]:
        """Return up to `limit` (1-100) currently servable publications for a company, newest first.

        Versions whose evidence permissions have lapsed at `at` are skipped. Scans
        at most MAX_PUBLICATION_SCAN (100) rows and raises rather than return a
        silently incomplete list.
        """
        if type(limit) is not int or not 1 <= limit <= 100:
            raise StorageError("Publication read limit must be 1–100.")
        ids = self.connection.execute("SELECT CASE WHEN typeof(p.version_id)='text' AND length(p.version_id)<=100 THEN p.version_id END FROM publications p JOIN research v ON v.id=p.version_id WHERE v.company_id=? ORDER BY p.published_at DESC,p.version_id LIMIT ?", (company_id, MAX_PUBLICATION_SCAN+1)).fetchall()
        results = []
        for index, (version_id,) in enumerate(ids):
            if index >= MAX_PUBLICATION_SCAN:
                raise StorageError("Publication eligibility scan exceeded its bounded window; coverage is unavailable rather than silently complete.")
            if not isinstance(version_id, str):
                raise StorageError("Stored publication lookup identity is invalid.")
            version = self.get_version(version_id)
            if any(not e.permissions.permits(at) for e in version.packet.evidence):
                continue
            results.append(self.get_published(version_id, at=at))
            if len(results) == limit:
                break
        return tuple(results)
